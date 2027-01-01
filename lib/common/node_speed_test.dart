import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/app_localizations.dart';
import 'package:bett_box/common/http.dart';
import 'package:bett_box/common/print.dart';
import 'package:bett_box/common/speed_test_store.dart';
import 'package:bett_box/common/utils.dart' show utils;
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TextSpan;

enum NodeSpeedTestStatus { idle, testing, done, error }

@immutable
class NodeSpeedTestValue {
  final NodeSpeedTestStatus status;
  final double bps;

  const NodeSpeedTestValue({
    this.status = NodeSpeedTestStatus.idle,
    this.bps = 0,
  });

  bool get isTesting => status == NodeSpeedTestStatus.testing;
}

/// 以“每秒多少 MB”展示（如 11.2M/s），更符合下载直觉。
String formatNodeSpeedBps(double bps) {
  final mbPerSec = bps / 8 / 1e6;
  if (mbPerSec <= 0) return '0M/s';
  if (mbPerSec >= 1024) return '${(mbPerSec / 1024).toStringAsFixed(2)}G/s';
  if (mbPerSec >= 100) return '${mbPerSec.toStringAsFixed(0)}M/s';
  if (mbPerSec < 10) return '${mbPerSec.toStringAsFixed(2)}M/s';
  return '${mbPerSec.toStringAsFixed(1)}M/s';
}

String formatNodeSpeedFull(double bps) {
  final mbPerSec = bps / 8 / 1e6;
  final mbps = bps / 1e6;
  return '${mbPerSec.toStringAsFixed(2)} MB/s (${mbps.toStringAsFixed(1)} Mbps)';
}

bool _isNonTestableName(String name) {
  final upper = name.toUpperCase();
  return upper == 'REJECT' || upper == 'REJECT-DROP' || upper == 'PASS';
}

bool _isNonTestableProxy(Proxy proxy) {
  return _isNonTestableName(proxy.name) ||
      proxy.type.toUpperCase() == 'REMATCH';
}

class NodeSpeedTestCoordinator extends ChangeNotifier {
  static const int durationSeconds = 5;
  static const int batchConcurrency = 3;
  static const int multiStreams = 4;
  static const int _singleStreamsFallback = 1;
  static const String _appleConfigUrl =
      'https://mensura.cdn-apple.com/api/v1/gm/config';
  static const String _cloudflareDownloadUrl =
      'https://speed.cloudflare.com/__down?bytes=25000000';
  static const int _downloadBytes = 25000000;

  final Map<String, NodeSpeedTestValue> _values = {};

  int _batchGeneration = 0;
  bool _batchRunning = false;
  String? _batchGroupName;

  String? _cachedAppleUrl;
  DateTime? _cachedAppleUrlTime;

  NodeSpeedTestValue valueOf(String proxyName) =>
      _values[proxyName] ?? const NodeSpeedTestValue();

  bool get isBatchRunning => _batchRunning;

  bool isTestingGroup(String groupName) =>
      _batchRunning && (_batchGroupName ?? '') == groupName;

  bool isTestingProxy(String proxyName) => valueOf(proxyName).isTesting;

  void _setValues(Iterable<String> names, NodeSpeedTestValue value) {
    for (final name in names) {
      _values[name] = value;
    }
    notifyListeners();
  }

  Future<void> testGroupSpeed(
    List<Proxy> proxies, {
    String? groupName,
  }) async {
    if (_batchRunning) return;
    if (globalState.appState.runTime == null) {
      globalState.showNotifier(appLocalizations.speedTestNeedCore);
      return;
    }

    if (await utils.isCellularNetwork()) {
      final res = await globalState.showMessage(
        message: TextSpan(text: appLocalizations.speedTestMobileDataTip),
        confirmText: appLocalizations.speedTestStart,
      );
      if (res != true) return;
    }

    final appController = globalState.appController;
    final leafToCards = <String, Set<String>>{};
    for (final proxy in proxies) {
      if (_isNonTestableProxy(proxy)) continue;
      final state = appController.getProxyCardState(proxy.name);
      final dialName = state.proxyName.isNotEmpty ? state.proxyName : proxy.name;
      if (dialName.isEmpty || _isNonTestableName(dialName)) continue;
      leafToCards.putIfAbsent(dialName, () => <String>{}).add(proxy.name);
    }
    if (leafToCards.isEmpty) return;

    final generation = ++_batchGeneration;
    _batchRunning = true;
    _batchGroupName = groupName ?? '';
    notifyListeners();

    final allCardNames = [
      for (final cards in leafToCards.values) ...cards,
    ];
    _setValues(
      allCardNames,
      const NodeSpeedTestValue(status: NodeSpeedTestStatus.testing),
    );

    int port = 0;
    var toolProxyAcquired = false;
    try {
      port = await clashCore.startToolProxy();
      if (port <= 0 || generation != _batchGeneration) {
        _markRemainingIdle(allCardNames, generation);
        return;
      }
      toolProxyAcquired = true;

      final settings = await _loadSettings();
      if (generation != _batchGeneration) {
        _markRemainingIdle(allCardNames, generation);
        return;
      }

      final downloadUrl = await _resolveDownloadUrl(
        settings,
        port: port,
        candidateNodes: leafToCards.keys.toList(),
        isCancelled: () => generation != _batchGeneration,
      );
      if (generation != _batchGeneration) {
        _markRemainingIdle(allCardNames, generation);
        return;
      }
      if (downloadUrl == null || downloadUrl.isEmpty) {
        _setValues(
          allCardNames,
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
        );
        return;
      }

      final streams = settings.multiThread ? multiStreams : 1;
      final queue = leafToCards.keys.toList();

      Future<void> worker() async {
        while (queue.isNotEmpty && generation == _batchGeneration) {
          final dialName = queue.removeAt(0);
          final cards = leafToCards[dialName]!;
          final bps = await _measureDownload(
            url: downloadUrl,
            route: clashCore.toolProxyRoute(dialName, port),
            streams: streams,
            duration: const Duration(seconds: durationSeconds),
            isCancelled: () => generation != _batchGeneration,
            onProgress: (currentBps) {
              if (generation != _batchGeneration) return;
              _setValues(cards, NodeSpeedTestValue(status: NodeSpeedTestStatus.testing, bps: currentBps));
            },
          );
          if (generation != _batchGeneration) return;
          final value = bps != null && bps > 0
              ? NodeSpeedTestValue(
                  status: NodeSpeedTestStatus.done,
                  bps: bps,
                )
              : const NodeSpeedTestValue(
                  status: NodeSpeedTestStatus.error,
                );
          _setValues(cards, value);
        }
      }

      await Future.wait(List.generate(batchConcurrency, (_) => worker()));
    } catch (e) {
      commonPrint.warn('Batch node speed test failed: $e');
      if (generation == _batchGeneration) {
        _setValues(
          allCardNames,
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
        );
      }
    } finally {
      if (generation == _batchGeneration) {
        _batchRunning = false;
        _batchGroupName = null;
        notifyListeners();
        globalState.appController.addSortNum();
      }
      if (toolProxyAcquired) {
        unawaited(clashCore.stopToolProxy());
      }
    }
  }

  Future<void> testSingleProxy(Proxy proxy) async {
    if (_isNonTestableProxy(proxy)) return;
    if (globalState.appState.runTime == null) {
      globalState.showNotifier(appLocalizations.speedTestNeedCore);
      return;
    }
    if (isTestingProxy(proxy.name)) return;

    final appController = globalState.appController;
    final state = appController.getProxyCardState(proxy.name);
    final dialName = state.proxyName.isNotEmpty ? state.proxyName : proxy.name;
    if (dialName.isEmpty || _isNonTestableName(dialName)) return;

    final proxyName = proxy.name;
    _setValues(
      [proxyName],
      const NodeSpeedTestValue(status: NodeSpeedTestStatus.testing),
    );

    var port = 0;
    var toolProxyAcquired = false;
    try {
      port = await clashCore.startToolProxy();
      if (port <= 0) {
        _setValues(
          [proxyName],
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
        );
        return;
      }
      toolProxyAcquired = true;
      final route = clashCore.toolProxyRoute(dialName, port);
      final settings = await _loadSettings();
      final downloadUrl = await _resolveDownloadUrl(
        settings,
        port: port,
        candidateNodes: [dialName],
        isCancelled: () => !isTestingProxy(proxyName),
      );
      if (!isTestingProxy(proxyName)) return;
      if (downloadUrl == null || downloadUrl.isEmpty) {
        _setValues(
          [proxyName],
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
        );
        return;
      }
      final bps = await _measureDownload(
        url: downloadUrl,
        route: route,
        streams: settings.multiThread ? multiStreams : _singleStreamsFallback,
        duration: const Duration(seconds: durationSeconds),
        isCancelled: () => !isTestingProxy(proxyName),
        onProgress: (currentBps) {
          if (!isTestingProxy(proxyName)) return;
          _setValues([proxyName], NodeSpeedTestValue(status: NodeSpeedTestStatus.testing, bps: currentBps));
        },
      );
      if (!isTestingProxy(proxyName)) return;
      _setValues(
        [proxyName],
        bps != null && bps > 0
            ? NodeSpeedTestValue(status: NodeSpeedTestStatus.done, bps: bps)
            : const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
      );
      globalState.appController.addSortNum();
    } catch (e) {
      commonPrint.warn('Single node speed test failed: $e');
      if (isTestingProxy(proxyName)) {
        _setValues(
          [proxyName],
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
        );
      }
    } finally {
      if (toolProxyAcquired) {
        unawaited(clashCore.stopToolProxy());
      }
    }
  }

  void _markRemainingIdle(Iterable<String> names, int generation) {
    if (generation != _batchGeneration) return;
    final next = Map<String, NodeSpeedTestValue>.from(_values);
    for (final name in names) {
      if (next[name]?.isTesting == true) {
        next[name] = const NodeSpeedTestValue();
      }
    }
    _values
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  Future<SpeedTestSettings> _loadSettings() async {
    try {
      final data = await speedTestStore.load();
      return data.settings.normalized;
    } catch (_) {
      return const SpeedTestSettings();
    }
  }

  Future<String?> _resolveDownloadUrl(
    SpeedTestSettings settings, {
    required int port,
    required List<String> candidateNodes,
    required bool Function() isCancelled,
  }) async {
    switch (settings.provider) {
      case SpeedTestProvider.cloudflare:
        return _cloudflareDownloadUrl;
      case SpeedTestProvider.apple:
        final now = DateTime.now();
        if (_cachedAppleUrl != null &&
            _cachedAppleUrlTime != null &&
            now.difference(_cachedAppleUrlTime!) <
                const Duration(minutes: 10)) {
          return _cachedAppleUrl;
        }
        for (final node in candidateNodes.take(3)) {
          if (isCancelled()) return null;
          final url = await _fetchAppleLargeUrl(
            clashCore.toolProxyRoute(node, port),
          );
          if (url != null && url.isNotEmpty) {
            _cachedAppleUrl = url;
            _cachedAppleUrlTime = DateTime.now();
            return url;
          }
        }
        return _cloudflareDownloadUrl;
      case SpeedTestProvider.speedtest:
        final host = settings.server?.host ?? '';
        if (host.isNotEmpty) {
          final base = host.startsWith('http')
              ? host.replaceAll(RegExp(r'/+$'), '')
              : 'https://$host';
          return '$base/download?size=$_downloadBytes';
        }
        return _cloudflareDownloadUrl;
    }
  }

  Future<String?> _fetchAppleLargeUrl(String route) async {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 6);
    client.findProxy = (_) => route;
    try {
      final request = await client.getUrl(Uri.parse(_appleConfigUrl));
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final urls = decoded['urls'];
      if (urls is! Map) return null;
      final large = urls['large_https_download_url'];
      if (large is String && large.startsWith('http')) return large;
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<double?> _measureDownload({
    required String url,
    required String route,
    required int streams,
    required Duration duration,
    required bool Function() isCancelled,
    void Function(double bps)? onProgress,
  }) async {
    var receivedBytes = 0;
    var lastSampleBytes = 0;
    var lastSampleUs = 0;
    var failedWorkers = 0;
    var windowStarted = false;
    final sw = Stopwatch();
    final completer = Completer<double?>();
    final clients = <HttpClient>[];
    final subscriptions = <StreamSubscription<List<int>>>[];
    Timer? measureTimer;
    Timer? progressTimer;
    Timer? hardTimeout;
    Timer? cancelPollTimer;

    void cleanup() {
      measureTimer?.cancel();
      progressTimer?.cancel();
      hardTimeout?.cancel();
      cancelPollTimer?.cancel();
      for (final sub in subscriptions) {
        unawaited(sub.cancel());
      }
      for (final client in clients) {
        client.close(force: true);
      }
      clients.clear();
      subscriptions.clear();
    }

    double? currentSpeed() {
      if (!sw.isRunning && !windowStarted) return null;
      final elapsedSec = sw.elapsedMicroseconds / 1e6;
      if (elapsedSec <= 0.3) return null;
      return receivedBytes * 8 / elapsedSec;
    }

    void completeWith(double? value) {
      if (completer.isCompleted) return;
      if (sw.isRunning) sw.stop();
      cleanup();
      completer.complete(value);
    }

    void onWorkerFailed() {
      failedWorkers++;
      if (windowStarted || completer.isCompleted) return;
      if (failedWorkers >= streams) completeWith(null);
    }

    hardTimeout = Timer(const Duration(seconds: 20), () {
      completeWith(windowStarted ? currentSpeed() : null);
    });
    cancelPollTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (isCancelled()) completeWith(null);
    });

    Future<void> runWorker() async {
      if (isCancelled()) {
        onWorkerFailed();
        return;
      }
      final client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 8)
        ..idleTimeout = const Duration(seconds: 15);
      client.findProxy = (_) =>
          BettboxHttpOverrides.isLoopback(Uri.parse(url).host)
          ? 'DIRECT'
          : route;
      clients.add(client);
      try {
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        request.followRedirects = true;
        final response = await request.close().timeout(
          const Duration(seconds: 12),
        );
        if (response.statusCode != HttpStatus.ok) {
          client.close(force: true);
          onWorkerFailed();
          return;
        }
        if (completer.isCompleted || isCancelled()) {
          client.close(force: true);
          return;
        }
        if (!windowStarted) {
          windowStarted = true;
          sw.start();
          lastSampleBytes = receivedBytes;
          lastSampleUs = 0;
          measureTimer = Timer(duration, () {
            completeWith(currentSpeed());
          });
          progressTimer = Timer.periodic(
            const Duration(milliseconds: 500),
            (_) {
              if (completer.isCompleted || !sw.isRunning || onProgress == null) {
                return;
              }
              final nowUs = sw.elapsedMicroseconds;
              final deltaUs = nowUs - lastSampleUs;
              if (deltaUs < 200000) return;
              final deltaBytes = receivedBytes - lastSampleBytes;
              lastSampleBytes = receivedBytes;
              lastSampleUs = nowUs;
              final instantBps = deltaBytes * 8 / (deltaUs / 1e6);
              onProgress(instantBps);
            },
          );
        }
        final sub = response.listen(
          (chunk) {
            if (sw.isRunning) receivedBytes += chunk.length;
          },
          onError: (_) {},
          onDone: () {},
          cancelOnError: true,
        );
        subscriptions.add(sub);
      } catch (_) {
        client.close(force: true);
        onWorkerFailed();
      }
    }

    for (var i = 0; i < streams; i++) {
      unawaited(runWorker());
    }

    final result = await completer.future;
    return result != null && result > 0 ? result : null;
  }
}

final nodeSpeedTestCoordinator = NodeSpeedTestCoordinator();

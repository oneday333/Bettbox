import 'dart:convert';

import 'package:bett_box/customization/build_config.dart';
import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/common/app_localizations.dart';
import 'package:bett_box/common/speed_test_store.dart';
import 'package:bett_box/common/utils.dart' show utils, UtilsNetwork;
import 'package:bett_box/models/models.dart';
import 'package:bett_box/services/native_speed_test.dart';
import 'package:bett_box/services/speed_test_tasks.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/proxies/common.dart' show proxyDelayTest;
import 'package:flutter/material.dart' show TextSpan;
import 'package:intl/intl.dart';

import 'controller.dart';
import 'models.dart';

String get speedTestBusyText => Intl.getCurrentLocale().startsWith('zh')
    ? '正在测速，请稍后再试或先取消当前任务'
    : 'A speed test is running. Wait or cancel the current test.';

class _NativeNodeSpeedTestBackend implements NodeSpeedTestBackend {
  @override
  bool get isCoreRunning => globalState.appState.runTime != null;
  @override
  Future<bool> confirmMobileData() async {
    if (!await utils.isCellularNetwork()) return true;
    return await globalState.showMessage(
          message: TextSpan(text: appLocalizations.speedTestMobileDataTip),
          confirmText: appLocalizations.speedTestStart,
        ) ==
        true;
  }

  @override
  Future<SpeedTestSettings> loadSettings() async =>
      (await speedTestStore.load()).settings;
  @override
  Future<SpeedTestState?> download(
    SpeedTestTask task,
    String proxy,
    SpeedTestSettings settings,
    void Function(double) onProgress,
  ) async {
    final listener = _NodeProgress(onProgress);
    clashMessage.addListener(listener);
    try {
      return await nativeSpeedTest.run(
        task,
        settings: settings,
        proxy: proxy,
        downloadOnly: true,
      );
    } finally {
      clashMessage.removeListener(listener);
    }
  }

  @override
  void resultsChanged() => globalState.appController.addSortNum();
  @override
  void showBusy() => globalState.showNotifier(speedTestBusyText);
  @override
  void showCoreRequired() =>
      globalState.showNotifier(appLocalizations.speedTestNeedCore);
  @override
  void showFailure() => globalState.showNotifier(
    Intl.getCurrentLocale().startsWith('zh')
        ? '测速失败，请重试'
        : 'Speed test failed. Please retry.',
  );
}

class _NodeProgress with AppMessageListener {
  _NodeProgress(this.callback);
  final void Function(double) callback;
  @override
  void onSpeedTest(SpeedTestState state) {
    if (state.speed.isFinite && state.speed > 0) callback(state.speed);
  }
}

/// Feeds manual speed test results into the Go health model. Never starts tests.
Future<void> reportManualSpeedSample(String proxyName, double bps) async {
  if (proxyName.isEmpty || !bps.isFinite || bps < 0) return;
  try {
    await clashCore.clashInterface.toolboxInvoke(
      ActionMethod.recordNodeSpeed,
      data: json.encode({'name': proxyName, 'bps': bps}),
    );
  } catch (_) {
    // Health scoring is optional; never fail a speed test on reporting errors.
  }
}

class NodeSpeedTestCoordinator extends NodeSpeedTestController {
  NodeSpeedTestCoordinator()
    : super(
        _NativeNodeSpeedTestBackend(),
        speedTestTasks,
        onSpeedMeasured: reportManualSpeedSample,
      );
  NodeSpeedTestTarget? _target(Proxy proxy) {
    if (const {
          'REJECT',
          'REJECT-DROP',
          'PASS',
        }.contains(proxy.name.toUpperCase()) ||
        proxy.type.toUpperCase() == 'REMATCH')
      return null;
    final state = globalState.appController.getProxyCardState(proxy.name);
    if (state.proxyName.isEmpty ||
        const {
          'REJECT',
          'REJECT-DROP',
          'PASS',
        }.contains(state.proxyName.toUpperCase()))
      return null;
    return NodeSpeedTestTarget(proxy.name, state.proxyName);
  }

  Future<void> testGroupSpeed(
    List<Proxy> proxies, {
    String? groupName,
    bool interrupt = true,
    void Function()? onCompleted,
  }) async {
    final completed = await testTargets(
      proxies.map(_target).whereType<NodeSpeedTestTarget>().toList(),
      groupName: groupName ?? '',
      interrupt: interrupt,
    );
    if (completed) onCompleted?.call();
  }

  Future<void> testSingleProxy(
    Proxy proxy, {
    String? testUrl,
    bool includeDelay = false,
  }) async {
    if (!CustomBuild.nodeSpeedTestEnabled) {
      if (includeDelay) await proxyDelayTest(proxy, testUrl);
      return;
    }
    final target = _target(proxy);
    if (target == null) return;
    await testTargets(
      [target],
      beforeDownload: includeDelay
          ? () => proxyDelayTest(proxy, testUrl)
          : null,
    );
  }
}

final nodeSpeedTestCoordinator = NodeSpeedTestCoordinator();

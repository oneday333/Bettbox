import 'dart:async';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 定制功能：策略组批量下载测速。
///
/// 与延迟测试完全独立：不触发延迟测试、不写入延迟数据。
/// 复用工具箱网络测速的内核接口 [ClashCore.startSpeedTest]，通过
/// `proxy` 参数指定每个节点出站，不切换用户当前选中的节点；
/// 测速源 / 协议 / 多线程沿用工具箱测速的现有设置，仅把时长
/// 覆盖为 5 秒，且只测下载：下载阶段结束、进入上传阶段时主动
/// 取消，取 `state.download`（单位 bps，与工具箱测速页一致，
/// 显示为 Mbps）作为结果。
///
/// 结果按节点名存内存 map，同名节点跨组共享；不落盘，重启清空。
class GroupSpeedTestCoordinator extends ChangeNotifier {
  static const downloadDurationSeconds = 5;
  static const nodeTimeout = Duration(seconds: 20);

  /// 节点名 -> 下载速度（bps）；值为 null 表示测速失败 / 超时。
  final Map<String, double?> _results = {};

  String? _testingGroupName;
  bool _isSingleTesting = false;
  String? _currentName;
  int _doneCount = 0;
  int _totalCount = 0;
  int _epoch = 0;

  /// 是否正在批量测速（整组）。
  bool get isTesting => _testingGroupName != null;

  /// 内核测速是单例：批量或单节点测速任一进行中都算忙，
  /// 此时新的单节点测速请求直接忽略，不排队。
  bool get isBusy => isTesting || _isSingleTesting;

  bool isTestingGroup(String groupName) => _testingGroupName == groupName;

  String? get currentName => _currentName;

  int get doneCount => _doneCount;

  int get totalCount => _totalCount;

  bool hasResult(String proxyName) => _results.containsKey(proxyName);

  /// 下载速度（bps）；未测或失败时为 null，用 [hasResult] 区分。
  double? resultOf(String proxyName) => _results[proxyName];

  bool _isNonTestable(Proxy proxy) {
    final name = proxy.name.toUpperCase();
    return name == 'REJECT' ||
        name == 'REJECT-DROP' ||
        name == 'PASS' ||
        proxy.type.toUpperCase() == 'REMATCH';
  }

  /// 取消正在进行的批量测速；已测出的结果保留。
  void cancel() {
    if (!isTesting) return;
    _epoch++;
    unawaited(clashCore.cancelSpeedTest());
  }

  Future<void> run(
    String groupName,
    List<Proxy> proxies, {
    VoidCallback? onFinished,
  }) async {
    if (isBusy) return;
    final names = <String>[];
    final seen = <String>{};
    for (final proxy in proxies) {
      if (_isNonTestable(proxy)) continue;
      if (seen.add(proxy.name)) names.add(proxy.name);
    }
    if (names.isEmpty) return;

    final epoch = _epoch;
    _testingGroupName = groupName;
    _doneCount = 0;
    _totalCount = names.length;
    _currentName = null;
    notifyListeners();
    try {
      final data = await speedTestStore.load();
      final settings = data.settings.normalized.copyWith(
        duration: downloadDurationSeconds,
      );
      for (final name in names) {
        if (epoch != _epoch) break;
        _currentName = name;
        notifyListeners();
        final result = await _testOne(settings, name);
        if (epoch != _epoch) break;
        _results[name] = result;
        _doneCount++;
        notifyListeners();
      }
    } finally {
      // 正常跑完或被 cancel() 打断都走这里清理状态；
      // cancel 时已测出的结果保留在 _results 中。
      _testingGroupName = null;
      _currentName = null;
      notifyListeners();
      onFinished?.call();
    }
  }

  /// 单节点下载测速（点击卡片延迟数字时触发，与延迟重测串行执行，
  /// 延迟在前，避免下载占满带宽把延迟测虚高）。
  ///
  /// 参数与批量一致：工具箱测速设置、duration=5、只测下载；
  /// 结果写回同一内存 map，卡片经 [ProxyDownloadSpeedText] 自动刷新。
  /// 批量测速或另一个单节点测速进行中时直接忽略（内核测速单例，
  /// 不排队），返回 false；实际执行了返回 true。
  Future<bool> runSingle(Proxy proxy, {VoidCallback? onFinished}) async {
    if (isBusy || _isNonTestable(proxy)) return false;
    _isSingleTesting = true;
    _currentName = proxy.name;
    notifyListeners();
    try {
      final data = await speedTestStore.load();
      final settings = data.settings.normalized.copyWith(
        duration: downloadDurationSeconds,
      );
      _results[proxy.name] = await _testOne(settings, proxy.name);
      return true;
    } finally {
      _isSingleTesting = false;
      _currentName = null;
      notifyListeners();
      onFinished?.call();
    }
  }

  /// 测单个节点的下载速度，返回 bps；失败 / 超时返回 null。
  Future<double?> _testOne(SpeedTestSettings settings, String name) async {
    SpeedTestState? latest;
    var cancelSent = false;
    void cancelCore() {
      if (cancelSent) return;
      cancelSent = true;
      unawaited(clashCore.cancelSpeedTest());
    }

    final listener = _SpeedTestListener((state) {
      latest = state;
      // 内核在下载阶段结束后先写入 state.download，再切到上传阶段；
      // 一进入上传阶段就取消，只保留下载结果，不测上传。
      if (state.phase == SpeedTestPhase.upload ||
          state.phase == SpeedTestPhase.done) {
        cancelCore();
      }
    });
    clashMessage.addListener(listener);
    try {
      final result = await clashCore
          .startSpeedTest(settings: settings, proxy: name)
          .timeout(
            nodeTimeout,
            onTimeout: () {
              cancelCore();
              return latest;
            },
          );
      final download = result?.download ?? latest?.download ?? 0;
      return download > 0 ? download : null;
    } catch (e) {
      commonPrint.warn('Group speed test failed for $name: $e');
      final download = latest?.download ?? 0;
      return download > 0 ? download : null;
    } finally {
      clashMessage.removeListener(listener);
    }
  }
}

class _SpeedTestListener with AppMessageListener {
  final void Function(SpeedTestState state) _onState;

  _SpeedTestListener(this._onState);

  @override
  void onSpeedTest(SpeedTestState state) => _onState(state);
}

final groupSpeedTestCoordinator = GroupSpeedTestCoordinator();

/// 与工具箱测速页 formatSpeedValue / formatSpeedUnit 同一口径：
/// 输入 bps，显示 Mbps（>= 1000 Mbps 显示 Gbps）。
String formatDownloadSpeed(double bps) {
  final mbps = bps / 1e6;
  if (mbps >= 1000) return '${(mbps / 1000).toStringAsFixed(2)} Gbps';
  return '${mbps.toStringAsFixed(1)} Mbps';
}

/// 策略组标题栏的「测网速」按钮：点击测该组全部节点的下载速度，
/// 测速中显示进度（如 7/32），再次点击取消。
class GroupSpeedTestButton extends StatelessWidget {
  final String groupName;
  final List<Proxy> Function() proxiesOf;
  final VoidCallback? onFinished;

  const GroupSpeedTestButton({
    super.key,
    required this.groupName,
    required this.proxiesOf,
    this.onFinished,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: groupSpeedTestCoordinator,
      builder: (_, _) {
        final coordinator = groupSpeedTestCoordinator;
        final isTestingThisGroup = coordinator.isTestingGroup(groupName);
        final isTestingOtherGroup =
            coordinator.isBusy && !isTestingThisGroup;
        return SizedBox(
          width: 52,
          height: 36,
          child: IconButton(
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            icon: isTestingThisGroup
                ? Text(
                    '${coordinator.doneCount}/${coordinator.totalCount}',
                    style: context.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: context.colorScheme.primary,
                    ),
                  )
                : Icon(context.resolveIcon(Icons.speed_rounded)),
            onPressed: isTestingOtherGroup
                ? null
                : isTestingThisGroup
                ? coordinator.cancel
                : () => coordinator.run(
                    groupName,
                    proxiesOf(),
                    onFinished: onFinished,
                  ),
            tooltip: appLocalizations.speedTest,
          ),
        );
      },
    );
  }
}

/// 节点卡片上的下载速度文本，显示在延迟数字之后（如 ` · 338.4 Mbps`）。
/// 未测时不占位；测速中显示小转圈；失败显示 ` · —`。
class ProxyDownloadSpeedText extends StatelessWidget {
  final Proxy proxy;

  const ProxyDownloadSpeedText({super.key, required this.proxy});

  bool get _isNonTestable {
    final name = proxy.name.toUpperCase();
    return name == 'REJECT' ||
        name == 'REJECT-DROP' ||
        name == 'PASS' ||
        proxy.type.toUpperCase() == 'REMATCH';
  }

  @override
  Widget build(BuildContext context) {
    if (_isNonTestable) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: groupSpeedTestCoordinator,
      builder: (_, _) {
        final coordinator = groupSpeedTestCoordinator;
        final labelSmallHeight = 14.0;
        if (coordinator.isBusy && coordinator.currentName == proxy.name) {
          return Padding(
            padding: const EdgeInsets.only(left: 6),
            child: RepaintBoundary(
              child: SizedBox.square(
                dimension: labelSmallHeight,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.colorScheme.primary,
                ),
              ),
            ),
          );
        }
        if (!coordinator.hasResult(proxy.name)) {
          return const SizedBox.shrink();
        }
        final result = coordinator.resultOf(proxy.name);
        return Text(
          result == null ? ' · —' : ' · ${formatDownloadSpeed(result)}',
          style: context.textTheme.labelSmall?.copyWith(
            overflow: TextOverflow.ellipsis,
            fontWeight: FontWeight.w600,
            color: result == null
                ? context.colorScheme.onSurfaceVariant
                : context.colorScheme.primary,
          ),
        );
      },
    );
  }
}

import 'package:bett_box/models/speed_test.dart';
import 'package:bett_box/services/speed_test_tasks.dart';
import 'package:flutter/foundation.dart';
import 'models.dart';

abstract class NodeSpeedTestBackend {
  bool get isCoreRunning;
  Future<bool> confirmMobileData();
  Future<SpeedTestSettings> loadSettings();
  Future<SpeedTestState?> download(SpeedTestTask task, String proxy,
      SpeedTestSettings settings, void Function(double) onProgress);
  void showBusy();
  void showCoreRequired();
  void showFailure();
  void resultsChanged();
}

class NodeSpeedTestController extends ChangeNotifier {
  NodeSpeedTestController(this.backend, this.tasks);
  final NodeSpeedTestBackend backend;
  final SpeedTestTaskManager tasks;
  final Map<String, NodeSpeedTestValue> _values = {};
  SpeedTestTask? _task;
  String? _groupName;
  int doneCount = 0;
  int totalCount = 0;

  NodeSpeedTestValue valueOf(String name) => _values[name] ?? const NodeSpeedTestValue();
  bool get isBatchRunning => _task?.kind == SpeedTestTaskKind.batch;
  bool get isRunning => _task != null;
  bool isTestingGroup(String name) => isBatchRunning && _groupName == name;
  bool isTestingProxy(String name) => valueOf(name).isTesting;
  Future<void> cancel() async { await _task?.cancel(); }

  void _set(Iterable<String> cards, NodeSpeedTestValue value) {
    for (final card in cards) { _values[card] = value; }
    notifyListeners();
  }

  Future<void> testTargets(List<NodeSpeedTestTarget> targets, {
    String? groupName, Future<void> Function()? beforeDownload,
  }) async {
    if (targets.isEmpty) return;
    if (!backend.isCoreRunning) { backend.showCoreRequired(); return; }
    final task = tasks.tryAcquire(groupName == null
        ? SpeedTestTaskKind.single : SpeedTestTaskKind.batch);
    if (task == null) { backend.showBusy(); return; }
    _task = task;
    _groupName = groupName;
    doneCount = 0;
    final aliases = <String, Set<String>>{};
    for (final target in targets) {
      aliases.putIfAbsent(target.proxyName, () => <String>{})
          .addAll([target.cardName, target.proxyName]);
    }
    totalCount = aliases.length;
    final previous = Map<String, NodeSpeedTestValue>.from(_values);
    final touched = <String>{};
    notifyListeners();
    try {
      if (!await backend.confirmMobileData() || task.isCancelled) return;
      if (beforeDownload != null && aliases.length == 1) {
        final only = aliases.entries.first;
        touched.addAll(only.value);
        _set(only.value, const NodeSpeedTestValue(status: NodeSpeedTestStatus.testing));
      }
      if (beforeDownload != null) await beforeDownload();
      if (task.isCancelled || !backend.isCoreRunning) return;
      final settings = (await backend.loadSettings()).normalized.copyWith(duration: 5);
      for (final entry in aliases.entries) {
        if (task.isCancelled || !backend.isCoreRunning) break;
        touched.addAll(entry.value);
        _set(entry.value, const NodeSpeedTestValue(status: NodeSpeedTestStatus.testing));
        try {
          final result = await backend.download(task, entry.key, settings, (bps) {
            if (!task.isCancelled) {
              _set(entry.value, NodeSpeedTestValue(status: NodeSpeedTestStatus.testing, bps: bps));
            }
          });
          if (task.isCancelled) break;
          final valid = result != null && result.error.isEmpty && !result.direct &&
              result.download.isFinite && result.download > 0;
          _set(entry.value, valid
              ? NodeSpeedTestValue(status: NodeSpeedTestStatus.done, bps: result?.download ?? 0)
              : const NodeSpeedTestValue(status: NodeSpeedTestStatus.error));
        } catch (_) {
          if (!task.isCancelled) {
            _set(entry.value, const NodeSpeedTestValue(status: NodeSpeedTestStatus.error));
          }
        }
        doneCount++;
        notifyListeners();
      }
    } catch (_) {
      backend.showFailure();
    } finally {
      for (final name in touched) {
        if (valueOf(name).isTesting) {
          _values[name] = previous[name] ?? const NodeSpeedTestValue();
        }
      }
      _task = null;
      _groupName = null;
      backend.resultsChanged();
      notifyListeners();
      tasks.release(task);
    }
  }
}

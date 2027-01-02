import 'dart:async';

import 'package:bett_box/models/speed_test.dart';
import 'package:bett_box/services/speed_test_tasks.dart';
import 'package:flutter/foundation.dart';

import 'models.dart';

abstract class NodeSpeedTestBackend {
  bool get isCoreRunning;
  Future<bool> confirmMobileData();
  Future<SpeedTestSettings> loadSettings();
  Future<SpeedTestState?> download(
    SpeedTestTask task,
    String proxy,
    SpeedTestSettings settings,
    void Function(double) onProgress,
  );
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
  SpeedTestTask? _leasedTask;
  String? _groupName;
  int _switchSerial = 0;
  int doneCount = 0;
  int totalCount = 0;

  NodeSpeedTestValue valueOf(String name) =>
      _values[name] ?? const NodeSpeedTestValue();
  bool get isBatchRunning => _task?.kind == SpeedTestTaskKind.batch;
  bool get isRunning => _task != null;
  bool isTestingGroup(String name) => isBatchRunning && _groupName == name;
  bool isTestingProxy(String name) => valueOf(name).isTesting;

  Future<void> cancel() async {
    _switchSerial++;
    final task = _task ?? _leasedTask;
    if (task != null) await task.cancel();
  }

  void _set(Iterable<String> cards, NodeSpeedTestValue value) {
    for (final card in cards) {
      _values[card] = value;
    }
    notifyListeners();
  }

  Future<SpeedTestTask?> _acquireTask(
    SpeedTestTaskKind kind, {
    required bool interrupt,
    required int serial,
  }) async {
    final running = _leasedTask;
    if (running != null) {
      if (!interrupt) {
        backend.showBusy();
        return null;
      }
      // Cancel our current node task; only start once it has released the lease.
      unawaited(running.cancel());
      final deadline = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(deadline)) {
        if (serial != _switchSerial) return null;
        final next = tasks.tryAcquire(kind);
        if (next != null) {
          _leasedTask = next;
          return next;
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      if (serial == _switchSerial) backend.showBusy();
      return null;
    }
    final task = tasks.tryAcquire(kind);
    if (task == null) {
      backend.showBusy();
    } else {
      _leasedTask = task;
    }
    return task;
  }

  Future<void> testTargets(
    List<NodeSpeedTestTarget> targets, {
    String? groupName,
    Future<void> Function()? beforeDownload,
    bool interrupt = true,
  }) async {
    if (targets.isEmpty) return;
    if (!backend.isCoreRunning) {
      backend.showCoreRequired();
      return;
    }
    final kind = groupName == null
        ? SpeedTestTaskKind.single
        : SpeedTestTaskKind.batch;
    final serial = ++_switchSerial;
    final task = await _acquireTask(kind, interrupt: interrupt, serial: serial);
    if (task == null) return;
    _task = task;
    _groupName = groupName;
    doneCount = 0;
    final aliases = <String, Set<String>>{};
    for (final target in targets) {
      aliases.putIfAbsent(target.proxyName, () => <String>{}).addAll([
        target.cardName,
        target.proxyName,
      ]);
    }
    totalCount = aliases.length;
    final previous = Map<String, NodeSpeedTestValue>.from(_values);
    final touched = <String>{};
    notifyListeners();
    try {
      final consented = await Future.any<bool>([
        backend.confirmMobileData(),
        task.whenCancelled.then((_) => false),
      ]);
      if (!consented || task.isCancelled || serial != _switchSerial) return;
      if (beforeDownload != null && aliases.length == 1) {
        final only = aliases.entries.first;
        touched.addAll(only.value);
        _set(
          only.value,
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.testing),
        );
      }
      if (beforeDownload != null) {
        await Future.any<void>([beforeDownload(), task.whenCancelled]);
      }
      if (task.isCancelled ||
          serial != _switchSerial ||
          !backend.isCoreRunning) {
        return;
      }
      final settings = (await backend.loadSettings()).normalized.copyWith(
        duration: nodeSpeedTestDurationSeconds,
      );
      for (final entry in aliases.entries) {
        if (task.isCancelled ||
            serial != _switchSerial ||
            !backend.isCoreRunning) {
          break;
        }
        touched.addAll(entry.value);
        _set(
          entry.value,
          const NodeSpeedTestValue(status: NodeSpeedTestStatus.testing),
        );
        try {
          final result = await backend.download(task, entry.key, settings, (
            bps,
          ) {
            if (!task.isCancelled && serial == _switchSerial) {
              _set(
                entry.value,
                NodeSpeedTestValue(
                  status: NodeSpeedTestStatus.testing,
                  bps: bps,
                ),
              );
            }
          });
          if (task.isCancelled || serial != _switchSerial) break;
          final valid =
              result != null &&
              result.error.isEmpty &&
              !result.direct &&
              result.download.isFinite &&
              result.download > 0;
          _set(
            entry.value,
            valid
                ? NodeSpeedTestValue(
                    status: NodeSpeedTestStatus.done,
                    bps: result.download,
                  )
                : const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
          );
        } catch (_) {
          if (!task.isCancelled && serial == _switchSerial) {
            _set(
              entry.value,
              const NodeSpeedTestValue(status: NodeSpeedTestStatus.error),
            );
          }
        }
        doneCount++;
        notifyListeners();
      }
    } catch (_) {
      if (!task.isCancelled) backend.showFailure();
    } finally {
      for (final name in touched) {
        if (valueOf(name).isTesting) {
          _values[name] = previous[name] ?? const NodeSpeedTestValue();
        }
      }
      if (identical(_task, task)) {
        _task = null;
        _groupName = null;
      }
      if (identical(_leasedTask, task)) {
        _leasedTask = null;
      }
      backend.resultsChanged();
      notifyListeners();
      tasks.release(task);
    }
  }
}

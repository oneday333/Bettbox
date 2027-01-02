import 'dart:async';

import 'package:flutter/foundation.dart';

enum SpeedTestTaskKind { single, batch, toolbox, probe }

/// The lease is released only after its native work has stopped.
class SpeedTestTask {
  SpeedTestTask._(this.id, this.kind, this.configurationRevision, this.configurationGeneration);
  final String id;
  final SpeedTestTaskKind kind;
  final int configurationRevision;
  final String configurationGeneration;
  final _finished = Completer<void>();
  final _cancelledCompleter = Completer<void>();
  Future<void> Function()? _cancelRequest;
  Future<void>? _cancelling;
  bool _cancelled = false;
  int _requestSerial = 0;
  String? requestId;
  bool get isCancelled => _cancelled;
  Future<void> get finished => _finished.future;
  Future<void> get whenCancelled => _cancelledCompleter.future;
  String nextRequest() => requestId = '$id-${++_requestSerial}';
  void bindCancellation(Future<void> Function()? cancel) {
    _cancelRequest = cancel;
    if (cancel != null && _cancelled) {
      _cancelling ??= cancel();
    }
  }

  Future<void> cancel() {
    if (!_cancelledCompleter.isCompleted) _cancelledCompleter.complete();
    if (_finished.isCompleted) return Future<void>.value();
    _cancelled = true;
    final request = _cancelRequest;
    if (request == null) return Future<void>.value();
    return _cancelling ??= request();
  }
}

class SpeedTestTaskManager extends ChangeNotifier {
  SpeedTestTask? _current;
  int _serial = 0;
  int _configurationRevision = 0;
  String _configurationGeneration = 'initial';
  bool _configurationReady = true;
  Future<void>? _configurationChange;
  int _configurationChangeDepth = 0;
  int get configurationRevision => _configurationRevision;
  String get configurationGeneration => _configurationGeneration;
  bool get configurationReady => _configurationReady;
  SpeedTestTask? get current => _current;
  bool get isBusy => _current != null || !_configurationReady;

  /// Call before replacing a profile, core configuration, or network context.
  /// New requests stay blocked until completeConfigurationChange is called.
  Future<void> beginConfigurationChange() {
    _configurationChangeDepth++;
    if (!_configurationReady) return _configurationChange ?? Future<void>.value();
    _configurationReady = false;
    _configurationRevision++;
    final task = _current;
    notifyListeners();
    return _configurationChange = () async {
      if (task == null) return;
      try { await task.cancel(); } catch (_) {
        // A failed acknowledgement never grants permission to reuse the core.
      }
      await task.finished;
    }();
  }

  void completeConfigurationChange(String generation) {
    if (_current != null) throw StateError('A speed test still owns the previous configuration');
    _configurationGeneration = generation;
    if (_configurationChangeDepth > 0) _configurationChangeDepth--;
    if (_configurationChangeDepth > 0) return;
    _configurationChange = null;
    _configurationReady = generation.isNotEmpty;
    notifyListeners();
  }

  /// Observes a fresh native snapshot even when no explicit transition ran.
  Future<void> observeConfigurationGeneration(String generation) async {
    if (generation == _configurationGeneration && _configurationReady) return;
    await beginConfigurationChange();
    completeConfigurationChange(generation);
  }

  bool isCurrentTask(SpeedTestTask task) =>
      identical(_current, task) && _configurationReady &&
      task.configurationRevision == _configurationRevision;
  SpeedTestTask? tryAcquire(SpeedTestTaskKind kind) {
    if (isBusy) return null;
    final task = SpeedTestTask._(
      '${DateTime.now().microsecondsSinceEpoch}-${++_serial}',
      kind,
      _configurationRevision,
      _configurationGeneration,
    );
    _current = task;
    notifyListeners();
    return task;
  }

  bool accepts(String? id) => id != null && _current != null &&
      isCurrentTask(_current!) && id == _current!.requestId;
  void release(SpeedTestTask task) {
    if (!identical(_current, task)) return;
    task.requestId = null;
    task.bindCancellation(null);
    _current = null;
    task._finished.complete();
    notifyListeners();
  }
}

final speedTestTasks = SpeedTestTaskManager();

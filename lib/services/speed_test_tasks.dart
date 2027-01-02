import 'dart:async';

import 'package:flutter/foundation.dart';

enum SpeedTestTaskKind { single, batch, toolbox, probe }

/// The lease is released only after its native work has stopped.
class SpeedTestTask {
  SpeedTestTask._(this.id, this.kind);
  final String id;
  final SpeedTestTaskKind kind;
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
  SpeedTestTask? get current => _current;
  bool get isBusy => _current != null;
  SpeedTestTask? tryAcquire(SpeedTestTaskKind kind) {
    if (isBusy) return null;
    final task = SpeedTestTask._(
      '${DateTime.now().microsecondsSinceEpoch}-${++_serial}',
      kind,
    );
    _current = task;
    notifyListeners();
    return task;
  }

  bool accepts(String? id) => id != null && id == _current?.requestId;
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

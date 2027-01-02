import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/models/models.dart';

import 'speed_test_tasks.dart';

/// The single adapter between task leases and the upstream native bridge.
class NativeSpeedTest {
  Future<SpeedTestState?> run(
    SpeedTestTask task, {
    required SpeedTestSettings settings,
    required String proxy,
    bool downloadOnly = false,
    bool probe = false,
  }) async {
    if (task.isCancelled || !speedTestTasks.isCurrentTask(task)) return null;
    final requestId = task.nextRequest();
    Future<void> cancel() => clashCore.cancelSpeedTest(taskId: requestId);
    task.bindCancellation(cancel);
    try {
      return await (probe
          ? clashCore.probeSpeedTest(
              settings: settings,
              proxy: proxy,
              taskId: requestId,
            )
          : clashCore.startSpeedTest(
              settings: settings,
              proxy: proxy,
              taskId: requestId,
              downloadOnly: downloadOnly,
            ));
    } catch (_) {
      // Native acknowledgement waits for this request to exit before reuse.
      await cancel();
      rethrow;
    } finally {
      task.bindCancellation(null);
      task.requestId = null;
    }
  }
}

final nativeSpeedTest = NativeSpeedTest();

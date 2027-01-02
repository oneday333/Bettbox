import 'dart:async';

import 'package:bett_box/features/node_speed_test/controller.dart';
import 'package:bett_box/features/node_speed_test/models.dart';
import 'package:bett_box/models/speed_test.dart';
import 'package:bett_box/services/speed_test_tasks.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeBackend implements NodeSpeedTestBackend {
  bool running = true;
  bool consent = true;
  int busy = 0;
  final calls = <String>[];
  Future<SpeedTestState?> Function(SpeedTestTask, String)? measure;
  @override
  bool get isCoreRunning => running;
  @override
  Future<bool> confirmMobileData() async => consent;
  @override
  Future<SpeedTestSettings> loadSettings() async => const SpeedTestSettings();
  @override
  Future<SpeedTestState?> download(
    SpeedTestTask task,
    String proxy,
    SpeedTestSettings settings,
    void Function(double) progress,
  ) async {
    calls.add(proxy);
    expect(settings.duration, 3);
    return measure == null
        ? const SpeedTestState(download: 80e6)
        : await measure!(task, proxy);
  }

  @override
  void showBusy() {
    busy++;
  }

  @override
  void showCoreRequired() {}
  @override
  void showFailure() {}
  @override
  void resultsChanged() {}
}

void main() {
  late SpeedTestTaskManager tasks;
  late FakeBackend backend;
  late NodeSpeedTestController controller;
  setUp(() {
    tasks = SpeedTestTaskManager();
    backend = FakeBackend();
    controller = NodeSpeedTestController(backend, tasks);
  });
  tearDown(() {
    controller.dispose();
    tasks.dispose();
  });

  test(
    'all entry points share an exclusive lease and stale IDs are ignored',
    () async {
      final first = tasks.tryAcquire(SpeedTestTaskKind.batch)!;
      final firstRequest = first.nextRequest();
      expect(tasks.tryAcquire(SpeedTestTaskKind.toolbox), isNull);
      expect(tasks.tryAcquire(SpeedTestTaskKind.probe), isNull);
      expect(tasks.accepts(firstRequest), isTrue);
      tasks.release(first);
      final next = tasks.tryAcquire(SpeedTestTaskKind.single)!;
      final nextRequest = next.nextRequest();
      tasks.release(first);
      expect(tasks.current, same(next));
      expect(tasks.accepts(firstRequest), isFalse);
      expect(tasks.accepts(nextRequest), isTrue);
      await first.cancel();
      expect(next.isCancelled, isFalse);
      tasks.release(next);
    },
  );

  test('a busy request provides feedback without doing partial work', () async {
    final toolbox = tasks.tryAcquire(SpeedTestTaskKind.toolbox)!;
    var delayCalled = false;
    await controller.testTargets(
      [const NodeSpeedTestTarget('A', 'A')],
      beforeDownload: () async {
        delayCalled = true;
      },
    );
    expect(backend.busy, 1);
    expect(delayCalled, isFalse);
    expect(backend.calls, isEmpty);
    tasks.release(toolbox);
  });

  test('delay finishes before the download starts', () async {
    final delay = Completer<void>();
    final started = Completer<void>();
    final run = controller.testTargets(
      [const NodeSpeedTestTarget('A', 'A')],
      beforeDownload: () {
        started.complete();
        return delay.future;
      },
    );
    await started.future;
    expect(backend.calls, isEmpty);
    expect(tasks.isBusy, isTrue);
    delay.complete();
    await run;
    expect(backend.calls, ['A']);
    expect(controller.valueOf('A').bps, 80e6);
    expect(tasks.isBusy, isFalse);
  });

  test('batch runs serially and deduplicates aliases', () async {
    final firstStarted = Completer<void>();
    final firstFinished = Completer<SpeedTestState>();
    backend.measure = (_, proxy) async {
      if (proxy == 'A') {
        firstStarted.complete();
        return firstFinished.future;
      }
      return const SpeedTestState(download: 40e6);
    };
    final run = controller.testTargets(const [
      NodeSpeedTestTarget('group', 'A'),
      NodeSpeedTestTarget('A', 'A'),
      NodeSpeedTestTarget('B', 'B'),
    ], groupName: 'G');
    await firstStarted.future;
    expect(backend.calls, ['A']);
    firstFinished.complete(const SpeedTestState(download: 80e6));
    await run;
    expect(backend.calls, ['A', 'B']);
    expect(controller.valueOf('group').bps, controller.valueOf('A').bps);
    expect(controller.doneCount, 2);
  });

  test(
    'cancelling retains the lease until the native request has stopped',
    () async {
      final started = Completer<void>();
      final stopped = Completer<SpeedTestState>();
      backend.measure = (task, _) {
        task.bindCancellation(() async {});
        started.complete();
        return stopped.future;
      };
      final run = controller.testTargets(const [
        NodeSpeedTestTarget('A', 'A'),
        NodeSpeedTestTarget('B', 'B'),
      ], groupName: 'G');
      await started.future;
      await controller.cancel();
      expect(tasks.tryAcquire(SpeedTestTaskKind.toolbox), isNull);
      stopped.complete(const SpeedTestState(download: 80e6));
      await run;
      expect(backend.calls, ['A']);
      expect(controller.valueOf('A').status, NodeSpeedTestStatus.idle);
      expect(tasks.isBusy, isFalse);
    },
  );

  test('declining cellular consent causes no delay or download', () async {
    backend.consent = false;
    await controller.testTargets([
      const NodeSpeedTestTarget('A', 'A'),
    ], beforeDownload: () => throw StateError('must not run'));
    expect(backend.calls, isEmpty);
    expect(tasks.isBusy, isFalse);
  });

  test(
    'direct traffic cannot be reported as a successful node result',
    () async {
      backend.measure = (_, _) async =>
          const SpeedTestState(download: 80e6, direct: true);
      await controller.testTargets([const NodeSpeedTestTarget('A', 'A')]);
      expect(controller.valueOf('A').status, NodeSpeedTestStatus.error);
      expect(controller.valueOf('A').bps, 0);
    },
  );

  test('one failed node does not abort the remaining batch', () async {
    backend.measure = (_, name) async {
      if (name == 'A') throw TimeoutException('connection');
      return const SpeedTestState(download: 80e6);
    };
    await controller.testTargets(const [
      NodeSpeedTestTarget('A', 'A'),
      NodeSpeedTestTarget('B', 'B'),
    ], groupName: 'G');
    expect(controller.valueOf('A').status, NodeSpeedTestStatus.error);
    expect(controller.valueOf('B').status, NodeSpeedTestStatus.done);
  });

  test('clicking another node immediately interrupts current download and runs new node', () async {
    final aStarted = Completer<void>();
    final aStopped = Completer<SpeedTestState>();
    backend.measure = (task, name) {
      if (name == 'A') {
        aStarted.complete();
        task.bindCancellation(() async {
          if (!aStopped.isCompleted) {
            aStopped.complete(const SpeedTestState(download: 999e6));
          }
        });
        return aStopped.future;
      }
      return Future.value(const SpeedTestState(download: 66e6));
    };
    final runA = controller.testTargets(const [NodeSpeedTestTarget('A', 'A')]);
    await aStarted.future;
    // Interrupt A with B without awaiting A first.
    final runB = controller.testTargets(const [NodeSpeedTestTarget('B', 'B')]);
    await Future.wait([runA, runB]);
    expect(backend.calls, ['A', 'B']);
    // Interrupted A result must not be written as a completed measurement.
    expect(controller.valueOf('A').status, isNot(NodeSpeedTestStatus.done));
    expect(controller.valueOf('B').status, NodeSpeedTestStatus.done);
    expect(controller.valueOf('B').bps, 66e6);
    expect(tasks.isBusy, isFalse);
  });

  test('rapid consecutive node clicks only run the latest target', () async {
    final aStarted = Completer<void>();
    backend.measure = (task, name) async {
      if (name == 'A') {
        aStarted.complete();
        await task.whenCancelled;
      }
      return const SpeedTestState(download: 50e6);
    };
    final runA = controller.testTargets(const [NodeSpeedTestTarget('A', 'A')]);
    await aStarted.future;
    final runB = controller.testTargets(const [NodeSpeedTestTarget('B', 'B')]);
    final runC = controller.testTargets(const [NodeSpeedTestTarget('C', 'C')]);
    await Future.wait([runA, runB, runC]);
    expect(backend.calls, isNot(contains('B')));
    expect(backend.calls.last, 'C');
    expect(controller.valueOf('C').status, NodeSpeedTestStatus.done);
    expect(tasks.isBusy, isFalse);
  });

  test(
    'beforeDownload delay is skipped once cancelled by a newer tap',
    () async {
      final never = Completer<void>();
      var delayCompleted = false;
      final runA = controller.testTargets(
        const [NodeSpeedTestTarget('A', 'A')],
        beforeDownload: () => never.future.whenComplete(() {
          delayCompleted = true;
        }),
      );
      final runB = controller.testTargets(const [
        NodeSpeedTestTarget('B', 'B'),
      ]);
      await Future.wait([runA, runB]);
      expect(delayCompleted, isFalse);
      expect(backend.calls, ['B']);
    },
  );

  test('manual speed results feed health samples and interrupted runs report false', () async {
    final samples = <String>[];
    final localController = NodeSpeedTestController(
      backend,
      tasks,
      onSpeedMeasured: (name, bps, scope) =>
          samples.add('$name:${bps.toStringAsFixed(0)}'),
    );
    addTearDown(localController.dispose);

    backend.measure = (_, name) async {
      if (name == 'B') throw TimeoutException('slow');
      if (name == 'C')
        return const SpeedTestState(download: 20e6, direct: true);
      return const SpeedTestState(download: 80e6);
    };
    final ok = await localController.testTargets(const [
      NodeSpeedTestTarget('A', 'A'),
      NodeSpeedTestTarget('B', 'B'),
      NodeSpeedTestTarget('C', 'C'),
    ], groupName: 'G');
    expect(ok, isTrue);
    // Direct traffic is never scored; failed manual downloads report 0 bps.
    expect(samples, ['A:80000000', 'B:0']);

    // A run cancelled mid-flight returns false and does not record a result.
    samples.clear();
    final started = Completer<void>();
    backend.measure = (task, name) async {
      started.complete();
      await task.whenCancelled;
      return const SpeedTestState(download: 99e6);
    };
    final pending = localController.testTargets(const [
      NodeSpeedTestTarget('D', 'D'),
    ], groupName: 'G');
    await started.future;
    await localController.cancel();
    final cancelledOk = await pending;
    expect(cancelledOk, isFalse);
    expect(samples, isEmpty);
  });

  test('configuration changes clear results, await native exit and reject late samples', () async {
    await controller.testTargets(const [NodeSpeedTestTarget('old', 'old')]);
    expect(controller.valueOf('old').status, NodeSpeedTestStatus.done);
    final started = Completer<void>();
    final stopped = Completer<SpeedTestState>();
    backend.measure = (task, _) {
      task.bindCancellation(() async {});
      started.complete();
      return stopped.future;
    };
    final run = controller.testTargets(const [NodeSpeedTestTarget('same-name', 'same-name')]);
    await started.future;
    var transitionFinished = false;
    final transition = tasks.beginConfigurationChange().then((_) {transitionFinished = true;});
    await Future<void>.delayed(Duration.zero);
    expect(transitionFinished, isFalse);
    expect(tasks.tryAcquire(SpeedTestTaskKind.single), isNull);
    expect(controller.valueOf('old').status, NodeSpeedTestStatus.idle);
    stopped.complete(const SpeedTestState(download: 999e6));
    expect(await run, isFalse);
    await transition;
    tasks.completeConfigurationChange('new-profile');
    expect(controller.valueOf('same-name').status, NodeSpeedTestStatus.idle);
    backend.measure = (_, _) async => const SpeedTestState(download: 12e6);
    expect(await controller.testTargets(const [NodeSpeedTestTarget('same-name', 'same-name')]), isTrue);
    expect(controller.valueOf('same-name').bps, 12e6);
  });

  test('nested lifecycle transitions stay blocked until outer completion', () async {
    await tasks.beginConfigurationChange();
    await tasks.beginConfigurationChange();
    tasks.completeConfigurationChange('inner');
    expect(tasks.configurationReady, isFalse);
    tasks.completeConfigurationChange('outer');
    expect(tasks.configurationReady, isTrue);
    await tasks.observeConfigurationGeneration('');
    expect(tasks.configurationReady, isFalse);
    await tasks.observeConfigurationGeneration('recovered');
    expect(tasks.configurationReady, isTrue);
  });

  test('health samples use the scope captured by the active task', () async {
    await tasks.observeConfigurationGeneration('native-scope');
    final scopes = <String>[];
    final local = NodeSpeedTestController(backend, tasks,
      onSpeedMeasured: (_, bps, scope) { scopes.add(scope); });
    addTearDown(local.dispose);
    await local.testTargets(const [NodeSpeedTestTarget('A', 'A')]);
    expect(scopes, ['native-scope']);
  });
}

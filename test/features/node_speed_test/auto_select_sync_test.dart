import 'dart:async';
import 'dart:convert';

import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/node_speed_test/airport_store.dart';
import 'package:bett_box/features/node_speed_test/auto_select_sync.dart';
import 'package:bett_box/features/node_speed_test/group_airport_filter.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/services/speed_test_tasks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AirportSpeedStore source;
  late GroupAirportFilterStore store;
  late SpeedTestTaskManager tasks;
  final groups = [const Group(type: GroupType.Selector, name: 'G',
    all: [Proxy(name: 'A', type: 'VLESS'), Proxy(name: 'B', type: 'VLESS')])];
  setUp(() {
    source = AirportSpeedStore()..options = const [
      AirportSpeedOption(id: 'airport-a', label: 'A', proxies: [Proxy(name: 'A', type: 'VLESS')]),
    ];
    store = GroupAirportFilterStore(persist: false, source: source);
    store.setSelectedAirports('G', ['airport-a'], profileId: 'p');
    tasks = SpeedTestTaskManager();
  });
  tearDown(() {store.dispose(); source.dispose(); tasks.dispose();});

  test('identical targets replay after successful native configuration change', () async {
    final sent = <Map<String, dynamic>>[];
    final syncer = GroupAutoSelectSyncer(store: store, tasks: tasks, send: (payload) async {
      sent.add(jsonDecode(payload) as Map<String, dynamic>);
    });
    addTearDown(syncer.dispose);
    syncer.schedule(groups: groups, profileId: 'p');
    await syncer.flushNow();
    syncer.schedule(groups: groups, profileId: 'p');
    await syncer.flushNow();
    expect(sent, hasLength(1));
    await tasks.observeConfigurationGeneration('reloaded');
    syncer.schedule(groups: groups, profileId: 'p');
    await syncer.flushNow();
    expect(sent, hasLength(2));
    expect(sent.last['scope'], 'reloaded');
    expect((sent.last['set'] as Map)['G'], ['A']);
  });

  test('zero-match airport is sent as explicit empty native pool', () async {
    String? payload;
    final syncer = GroupAutoSelectSyncer(store: store, tasks: tasks, send: (value) async {payload = value;});
    addTearDown(syncer.dispose);
    syncer.schedule(groups: [const Group(type: GroupType.Selector, name: 'G',
      all: [Proxy(name: 'B', type: 'VLESS')])], profileId: 'p');
    await syncer.flushNow();
    final decoded = jsonDecode(payload!) as Map;
    expect((decoded['set'] as Map)['G'], isEmpty);
  });

  test('late old acknowledgement cannot suppress replay for the new context', () async {
    final first = Completer<void>();
    final sent = <String>[];
    final syncer = GroupAutoSelectSyncer(store: store, tasks: tasks, send: (payload) async {
      sent.add((jsonDecode(payload) as Map)['scope'] as String);
      if (sent.length == 1) await first.future;
    });
    addTearDown(syncer.dispose);
    syncer.schedule(groups: groups, profileId: 'p');
    final pending = syncer.flushNow();
    await tasks.observeConfigurationGeneration('new');
    syncer.schedule(groups: groups, profileId: 'p');
    await syncer.flushNow();
    first.complete();
    await pending;
    await syncer.flushNow();
    expect(sent, ['initial', 'new']);
  });
}

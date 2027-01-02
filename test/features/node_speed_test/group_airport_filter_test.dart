import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/node_speed_test/airport_store.dart';
import 'package:bett_box/features/node_speed_test/group_airport_filter.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/models/core.dart';
import 'package:bett_box/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

Group _group(String name, List<Proxy> all) =>
    Group(type: GroupType.Selector, name: name, all: all);

Proxy _p(String name, {String type = 'VLESS'}) => Proxy(name: name, type: type);

Future<AirportSpeedStore> _loadedSource(List<Group> groups) async {
  final source = AirportSpeedStore();
  await source.load(
    groups: groups,
    profile: const Profile(
      id: 'p1',
      label: '合并订阅',
      autoUpdateDuration: Duration(days: 1),
      bundle: ProfileBundle(
        members: [
          BundleMember(id: 'm1', prefix: 'A机场'),
          BundleMember(id: 'm2', prefix: 'B机场'),
        ],
      ),
    ),
    allProfiles: const [
      Profile(id: 'm1', label: '甲机场', autoUpdateDuration: Duration(days: 1)),
      Profile(id: 'm2', label: '乙机场', autoUpdateDuration: Duration(days: 1)),
    ],
    providers: const [],
    loadProviderNodes: (_) async => const [],
    force: true,
  );
  return source;
}

String _optionId(GroupAirportFilterStore store, String label) {
  return store.source.options.firstWhere((option) => option.label == label).id;
}

void main() {
  group('GroupAirportFilterStore', () {
    late List<Group> groups;
    late GroupAirportFilterStore store;

    setUp(() async {
      groups = [
        _group('香港', [
          _p('[ A机场 ] - HK-1'),
          _p('[ B机场 ] - HK-2'),
          _p('[ A机场 ] - HK-3'),
          _p('DIRECT'),
        ]),
        _group('手动选择', [
          _p('[ A机场 ] - HK-1'),
          _p('[ A机场 ] - US-1'),
          _p('[ B机场 ] - HK-2'),
          _p('[ B机场 ] - JP-1'),
          _p('DIRECT'),
        ]),
      ];
      final source = await _loadedSource(groups);
      store = GroupAirportFilterStore(persist: false, source: source);
    });

    tearDown(() {
      store.dispose();
    });

    test('no filter returns original list instance and full group', () {
      final all = groups[0].all;
      final out = store.filterProxies('香港', all, profileId: 'p1');
      expect(identical(out, all), isTrue);
      expect(store.hasFilter('香港', profileId: 'p1'), isFalse);
    });

    test('auto companion stays visible for UI but excluded from pool', () {
      const companionName = '香港-自动';
      final companionGroup = Group(
        type: GroupType.URLTest,
        name: companionName,
        hidden: true,
        icon: kAutoSelectCompanionIcon,
        autoSelectParent: '香港',
      );
      expect(isAutoSelectCompanionGroup(companionGroup), isTrue);
      final all = [
        _p(companionName, type: 'URLTest'),
        _p('[ A机场 ] - HK-1'),
        _p('[ B机场 ] - HK-2'),
        _p('[ A机场 ] - HK-3'),
      ];
      store.updateAutoCompanions([companionGroup]);
      final aId = _optionId(store, '甲机场');
      store.setSelectedAirports('香港', [aId], profileId: 'p1');

      final ui = store.filterProxies(
        '香港',
        all,
        profileId: 'p1',
        includeAutoCompanion: true,
      );
      expect(ui.map((p) => p.name).toList(), [
        companionName,
        '[ A机场 ] - HK-1',
        '[ A机场 ] - HK-3',
      ]);

      final pool = store.filterProxies('香港', all, profileId: 'p1');
      expect(pool.map((p) => p.name).toList(), [
        '[ A机场 ] - HK-1',
        '[ A机场 ] - HK-3',
      ]);
    });

    test(
      'single airport filter intersects with group nodes and keeps order',
      () {
        final aId = _optionId(store, '甲机场');
        store.setSelectedAirports('香港', [aId], profileId: 'p1');

        expect(store.hasFilter('香港', profileId: 'p1'), isTrue);
        final hk = store.filterProxies('香港', groups[0].all, profileId: 'p1');
        expect(hk.map((p) => p.name).toList(), [
          '[ A机场 ] - HK-1',
          '[ A机场 ] - HK-3',
        ]);
        expect(store.selectedLabels('香港', profileId: 'p1'), ['甲机场']);

        // Unedited sibling group remains untouched.
        final siblingAll = groups[1].all;
        final other = store.filterProxies('手动选择', siblingAll, profileId: 'p1');
        expect(identical(other, siblingAll), isTrue);
      },
    );

    test(
      'multi-select unions selected airports; candidates count in-group only',
      () {
        final aId = _optionId(store, '甲机场');
        final bId = _optionId(store, '乙机场');

        final candidates = store.candidatesForGroup(groups[0].all);
        expect(candidates.length, 2);
        expect(candidates[0].inGroupCount, 2);
        expect(candidates[1].inGroupCount, 1);

        // Pass in reverse click order: output must keep group order and label
        // list must follow catalog order.
        store.setSelectedAirports('香港', [bId, aId], profileId: 'p1');
        final hk = store.filterProxies('香港', groups[0].all, profileId: 'p1');
        expect(hk.map((p) => p.name).toList(), [
          '[ A机场 ] - HK-1',
          '[ B机场 ] - HK-2',
          '[ A机场 ] - HK-3',
        ]);
        expect(store.selectedLabels('香港', profileId: 'p1'), ['甲机场', '乙机场']);

        final hkCached = store.filterProxies(
          '香港',
          groups[0].all,
          profileId: 'p1',
        );
        expect(identical(hk, hkCached), isTrue);

        store.clearFilter('香港', profileId: 'p1');
        final fullHk = groups[0].all;
        final cleared = store.filterProxies('香港', fullHk, profileId: 'p1');
        expect(identical(cleared, fullHk), isTrue);
      },
    );

    test('profile isolation and explicit zero matches never widen the pool', () {
      final aId = _optionId(store, '甲机场');
      store.setSelectedAirports('香港', [aId], profileId: 'p1');

      expect(store.hasFilter('香港', profileId: 'p2'), isFalse);
      store.setSelectedAirports('香港', ['bundle:unknown'], profileId: 'p2');
      expect(store.hasFilter('香港', profileId: 'p2'), isFalse);
      final p2All = groups[0].all;
      expect(
        identical(store.filterProxies('香港', p2All, profileId: 'p2'), p2All),
        isTrue,
      );

      final changedGroup = [_p('[ C机场 ] - X1'), _p('DIRECT')];
      final fallback = store.filterProxies('香港', changedGroup, profileId: 'p1');
      expect(fallback, isEmpty);
    });

    test('an empty selected airport keeps only UI auto entry and no test targets', () {
      final aId = _optionId(store, '甲机场');
      store.setSelectedAirports('香港', [aId], profileId: 'p1');
      store.updateAutoCompanions([const Group(
        type: GroupType.URLTest, name: '香港-自动', hidden: true,
        autoSelectParent: '香港',
      )]);
      final remaining = [_p('香港-自动', type: 'URLTest'), _p('[ B机场 ] - HK-2')];
      expect(store.filterProxies('香港', remaining, profileId: 'p1'), isEmpty);
      expect(store.filterProxies('香港', remaining, profileId: 'p1',
        includeAutoCompanion: true).map((p) => p.name), ['香港-自动']);
      expect(store.hasFilter('香港', profileId: 'p1'), isTrue);
    });

    test('an icon alone cannot identify a native auto companion', () {
      expect(isAutoSelectCompanionGroup(const Group(
        type: GroupType.URLTest, name: 'User group', hidden: true,
        icon: kAutoSelectCompanionIcon,
      )), isFalse);
    });

    test('saved restrictions stay empty while the next catalog is loading', () {
      final aId = _optionId(store, '甲机场');
      store.setSelectedAirports('香港', [aId], profileId: 'p1');
      store.source.invalidateConfiguration();
      expect(store.hasFilter('香港', profileId: 'p1'), isTrue);
      expect(store.filterProxies('香港', groups[0].all, profileId: 'p1'), isEmpty);
    });
  });

  test('concurrent AirportSpeedStore.load shares in-flight future and fetches once', () async {
    final store = AirportSpeedStore();
    var providerCalls = 0;
    final groups = [
      _group('手动选择', [_p('node1'), _p('node2')]),
    ];
    final providers = [
      ExternalProvider(
        name: 'sub1',
        type: 'Proxy',
        count: 2,
        vehicleType: 'HTTP',
        updateAt: DateTime.utc(2027, 1, 1),
      ),
    ];
    Future<List<String>> loadProvider(String name) async {
      providerCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return ['node1', 'node2'];
    }

    final f1 = store.load(
      groups: groups,
      profile: null,
      allProfiles: const [],
      providers: providers,
      loadProviderNodes: loadProvider,
    );
    final f2 = store.load(
      groups: groups,
      profile: null,
      allProfiles: const [],
      providers: providers,
      loadProviderNodes: loadProvider,
    );
    expect(identical(f1, f2), isTrue);
    await Future.wait([f1, f2]);
    expect(providerCalls, 1);
    expect(store.loading, isFalse);
    expect(store.options, hasLength(1));
    expect(store.options.first.count, 2);
  });
}

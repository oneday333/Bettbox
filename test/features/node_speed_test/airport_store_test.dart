import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/node_speed_test/airport_store.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/models/core.dart';
import 'package:bett_box/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

Group _group(String name, List<Proxy> all) =>
    Group(type: GroupType.Selector, name: name, all: all);

Proxy _p(String name, {String type = 'VLESS'}) => Proxy(name: name, type: type);

ExternalProvider _provider(
  String name, {
  String type = 'Proxy',
  int count = 2,
}) => ExternalProvider(
  name: name,
  type: type,
  count: count,
  vehicleType: 'HTTP',
  updateAt: DateTime.utc(2027, 1, 1),
);

void main() {
  test(
    'bundle prefix matching collects airport nodes and filters special entries',
    () {
      final groups = [
        _group('手动选择', [
          _p('[ 香港机场 ] - HK-01'),
          _p('[香港机场] - HK-02'),
          _p('[ 日本机场 ] - JP-01'),
          _p('REJECT'),
          _p('手动选择', type: 'Selector'),
          _p('[ 香港机场 ] - REMATCH', type: 'REMATCH'),
        ]),
      ];
      final options = buildBundleAirportOptions(
        groups: groups,
        members: const [
          BundleMember(id: 'm1', prefix: '香港机场'),
          BundleMember(id: 'm2', prefix: '日本机场'),
          BundleMember(id: 'm3', prefix: '空机场'),
        ],
        profileLabels: const {'m1': '我的香港机场'},
      );
      expect(options, hasLength(2));
      expect(options.first.id, 'bundle:m1');
      expect(options.first.label, '我的香港机场');
      expect(
        options.first.proxies.map((e) => e.name).toList(),
        containsAll(<String>['[ 香港机场 ] - HK-01', '[香港机场] - HK-02']),
      );
      expect(options.first.count, 2);
      expect(options[1].label, '日本机场');
      expect(options[1].count, 1);
    },
  );

  test('same airport label merges and deduplicates proxies', () {
    final groups = [
      _group('G', [
        _p('[ A ] - 1'),
        _p('[ A ] - 2'),
        _p('shared'),
        _p('shared'),
      ]),
    ];
    final options = buildBundleAirportOptions(
      groups: groups,
      members: const [
        BundleMember(id: 'm1', prefix: 'A'),
        BundleMember(id: 'm2', prefix: 'A'),
      ],
      profileLabels: const {'m1': '重复名', 'm2': '重复名'},
    );
    expect(options, hasLength(1));
    expect(options.single.label, '重复名');
    expect(options.single.count, 2);
  });

  test(
    'provider options map existing proxies and keep fallback for unseen nodes',
    () {
      final groups = [
        _group('G', [_p('HK 01', type: 'Trojan'), _p('HK 02', type: 'SS')]),
      ];
      final options = buildProviderAirportOptions(
        groups: groups,
        providerOrder: const ['机场P1', '机场P2', '空Provider'],
        providerNodes: const {
          '机场P1': ['HK 01', 'HK-ONLY-PROVIDER', 'REJECT'],
          '机场P2': ['HK 02'],
          '空Provider': [],
        },
      );
      expect(options, hasLength(2));
      expect(options[0].label, '机场P1');
      expect(options[0].count, 2);
      expect(options[0].proxies[0].type, 'Trojan');
      expect(options[1].proxies.single.name, 'HK 02');
    },
  );

  test('fallback option excludes group names and special nodes', () {
    final groups = [
      _group('SelectorA', [
        _p('n1'),
        _p('n2'),
        _p('SelectorB', type: 'Selector'),
        _p('PASS'),
      ]),
      _group('SelectorB', [_p('n2'), _p('n3')]),
    ];
    final fallback = buildFallbackAirportOption(groups: groups, label: '订阅X');
    expect(fallback.label, '订阅X');
    expect(
      fallback.proxies.map((e) => e.name).toList(),
      unorderedEquals(<String>['n1', 'n2', 'n3']),
    );
  });

  test(
    'store load uses bundle match first and selects first airport by default',
    () async {
      final groups = [
        _group('手动选择', [_p('[ Air1 ] - 1'), _p('[ Air2 ] - 1')]),
      ];
      final profile = Profile(
        id: 'p1',
        label: 'Bundle',
        autoUpdateDuration: const Duration(days: 1),
        bundle: const ProfileBundle(
          members: [
            BundleMember(id: 'm1', prefix: 'Air1'),
            BundleMember(id: 'm2', prefix: 'Air2'),
          ],
        ),
      );
      final store = AirportSpeedStore();
      var providerQueries = 0;
      await store.load(
        groups: groups,
        profile: profile,
        allProfiles: [profile],
        providers: [_provider('prov1')],
        loadProviderNodes: (name) async {
          providerQueries++;
          return ['should not be used'];
        },
      );
      expect(providerQueries, 0);
      expect(store.options, hasLength(2));
      expect(store.selectedId, store.options.first.id);
      expect(store.selectedProxies.single.name, '[ Air1 ] - 1');
      expect(store.sortBySpeed, isTrue);
      store.toggleSortBySpeed();
      expect(store.sortBySpeed, isFalse);
    },
  );

  test('store load falls back to proxy providers when not bundle', () async {
    final groups = [
      _group('手动选择', [_p('nodeA'), _p('nodeB')]),
    ];
    final profile = Profile(
      id: 'p2',
      label: 'Single',
      autoUpdateDuration: const Duration(days: 1),
    );
    final store = AirportSpeedStore();
    await store.load(
      groups: groups,
      profile: profile,
      allProfiles: [profile],
      providers: [
        _provider('机场X'),
        _provider('规则集', type: 'Rule'),
      ],
      loadProviderNodes: (name) async =>
          name == '机场X' ? ['nodeA'] : const ['ignored'],
    );
    expect(store.options, hasLength(1));
    expect(store.options.single.label, '机场X');
    expect(store.selectedProxies.single.name, 'nodeA');
  });

  test(
    'bundle members with null prefix use derived bundlePrefixOf label prefix',
    () async {
      // Mirrors bundles.dart: prefix = member.prefix ?? bundlePrefixOf(label).
      expect(bundleDefaultPrefixOf('奶昔机场 官方'), '奶昔');
      expect(bundleDefaultPrefixOf('Nexitally Cloud'), 'Nexitally');
      final groups = [
        _group('手动选择', [
          _p('[ 奶昔 ] - HK 01'),
          _p('[ 奶昔 ] - JP 01'),
          _p('[ Nexitally ] - US 01'),
        ]),
      ];
      final profile = Profile(
        id: 'p-bundle',
        label: '合并订阅',
        autoUpdateDuration: const Duration(days: 1),
        bundle: const ProfileBundle(
          members: [
            BundleMember(id: 'm1'),
            BundleMember(id: 'm2'),
          ],
        ),
      );
      final store = AirportSpeedStore();
      await store.load(
        groups: groups,
        profile: profile,
        allProfiles: [
          Profile(
            id: 'm1',
            label: '奶昔机场',
            autoUpdateDuration: const Duration(days: 1),
          ),
          Profile(
            id: 'm2',
            label: 'Nexitally 专线',
            autoUpdateDuration: const Duration(days: 1),
          ),
        ],
        providers: const [],
        loadProviderNodes: (_) async => const [],
      );
      expect(store.options, hasLength(2));
      expect(store.options[0].label, '奶昔机场');
      expect(store.options[0].count, 2);
      expect(
        store.selectedProxies.map((e) => e.name),
        contains('[ 奶昔 ] - HK 01'),
      );
      store.select(store.options[1].id);
      expect(store.selectedProxies.map((e) => e.name).toList(), [
        '[ Nexitally ] - US 01',
      ]);
    },
  );

  test('virtual group has expected name and Selector type', () {
    final group = AirportSpeedStore.virtualGroup();
    expect(group.type, GroupType.Selector);
    expect(group.name, isNotEmpty);
  });

  test('same-count node replacements rebuild the airport catalog', () async {
    final store = AirportSpeedStore();
    final profile = Profile(id: 'p', label: 'P', autoUpdateDuration: const Duration(days: 1));
    Future<void> load(List<String> names) => store.load(
      groups: [_group('G', names.map((name) => _p(name)).toList())],
      profile: profile, allProfiles: [profile], providers: const [],
      loadProviderNodes: (_) async => const [],
    );
    await load(['a', 'b']);
    await load(['a', 'c']);
    expect(store.selectedProxies.map((proxy) => proxy.name), ['a', 'c']);
  });

  test('provider revision reloads same-count provider membership', () async {
    final store = AirportSpeedStore();
    var calls = 0;
    Future<void> load(DateTime revision, String node) => store.load(
      groups: [_group('G', [_p('a'), _p('b')])],
      profile: null, allProfiles: const [],
      providers: [ExternalProvider(name: 'P', type: 'Proxy', count: 1, vehicleType: 'HTTP', updateAt: revision)],
      loadProviderNodes: (_) async { calls++; return [node]; },
    );
    await load(DateTime.utc(2027, 1, 1), 'a');
    await load(DateTime.utc(2027, 1, 2), 'b');
    expect(calls, 2);
    expect(store.selectedProxies.single.name, 'b');
  });
}

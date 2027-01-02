import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/models/core.dart';
import 'package:bett_box/models/profile.dart';

import 'models.dart';

@immutable
class AirportSpeedOption {
  const AirportSpeedOption({
    required this.id,
    required this.label,
    required this.proxies,
  });

  final String id;
  final String label;
  final List<Proxy> proxies;

  int get count => proxies.length;
}

bool _isSpecialProxyName(String name) {
  return switch (name.toUpperCase()) {
    'REJECT' ||
    'REJECT-DROP' ||
    'PASS' ||
    'PASS-RULE' ||
    'COMPATIBLE' ||
    'DNS' => true,
    _ => false,
  };
}

Map<String, Proxy> _leafProxyIndex(List<Group> groups) {
  final groupNames = {for (final group in groups) group.name};
  final map = <String, Proxy>{};
  for (final group in groups) {
    for (final proxy in group.all) {
      if (groupNames.contains(proxy.name) || _isSpecialProxyName(proxy.name)) {
        continue;
      }
      if (proxy.type.toUpperCase() == 'REMATCH') continue;
      map.putIfAbsent(proxy.name, () => proxy);
    }
  }
  return map;
}

List<Proxy> _dedupeProxies(Iterable<Proxy> proxies) {
  final seen = <String>{};
  final result = <Proxy>[];
  for (final proxy in proxies) {
    if (proxy.name.isEmpty || _isSpecialProxyName(proxy.name)) continue;
    if (proxy.type.toUpperCase() == 'REMATCH') continue;
    if (seen.add(proxy.name)) result.add(proxy);
  }
  return result;
}

final _bundlePrefixStart = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _bundlePrefixPattern = RegExp(
  r'^(?:\p{Script=Han}{1,2}|(?:(?!\p{Script=Han})[\p{L}\p{N}])+)',
  unicode: true,
);

/// Mirrors `bundlePrefixOf` in `lib/common/managed_script.dart`, which is the
/// default prefix used by `bundles.dart` when `BundleMember.prefix` is null.
String bundleDefaultPrefixOf(String label) {
  final text = label.trim();
  final start = text.indexOf(_bundlePrefixStart);
  if (start < 0) return text;
  return _bundlePrefixPattern.firstMatch(text.substring(start))?.group(0) ??
      text;
}

List<AirportSpeedOption> buildBundleAirportOptions({
  required List<Group> groups,
  required List<BundleMember> members,
  required Map<String, String> profileLabels,
}) {
  final byName = _leafProxyIndex(groups);
  final options = <AirportSpeedOption>[];
  for (final member in members) {
    final rawPrefix = member.prefix;
    // Explicitly cleared prefix ('') leaves nodes unprefixed; null means the
    // merge controller derived bundlePrefixOf(label).
    if (rawPrefix != null && rawPrefix.trim().isEmpty) continue;
    final prefix = rawPrefix != null
        ? rawPrefix.trim()
        : bundleDefaultPrefixOf(profileLabels[member.id] ?? '');
    final label = (profileLabels[member.id] ?? '').trim().isNotEmpty
        ? profileLabels[member.id]!.trim()
        : prefix;
    if (prefix.isEmpty || label.isEmpty) continue;
    final tokenA = '[ $prefix ] - ';
    final tokenB = '[$prefix] - ';
    final matches = <Proxy>[
      for (final entry in byName.entries)
        if (entry.key.startsWith(tokenA) || entry.key.startsWith(tokenB))
          entry.value,
    ];
    if (matches.isEmpty) continue;
    options.add(
      AirportSpeedOption(
        id: 'bundle:${member.id}',
        label: label,
        proxies: matches,
      ),
    );
  }
  return _mergeSameLabelOptions(options);
}

List<AirportSpeedOption> buildProviderAirportOptions({
  required List<Group> groups,
  required List<String> providerOrder,
  required Map<String, List<String>> providerNodes,
}) {
  final byName = _leafProxyIndex(groups);
  final options = <AirportSpeedOption>[];
  for (final name in providerOrder) {
    final nodes = providerNodes[name];
    if (nodes == null || nodes.isEmpty) continue;
    final proxies = <Proxy>[
      for (final nodeName in nodes)
        if (nodeName.isNotEmpty)
          byName[nodeName] ?? Proxy(name: nodeName, type: ''),
    ];
    final clean = _dedupeProxies(proxies);
    if (clean.isEmpty) continue;
    options.add(
      AirportSpeedOption(id: 'provider:$name', label: name, proxies: clean),
    );
  }
  return _mergeSameLabelOptions(options);
}

AirportSpeedOption buildFallbackAirportOption({
  required List<Group> groups,
  required String label,
}) {
  final byName = _leafProxyIndex(groups);
  final ordered = <Proxy>[];
  final seenGroups = <String>{};
  // Prefer larger selector groups first so nodes appear in a familiar order.
  final sortedGroups = [...groups]
    ..sort((a, b) => b.all.length.compareTo(a.all.length));
  for (final group in sortedGroups) {
    if (group.hidden == true || !seenGroups.add(group.name)) continue;
    for (final proxy in group.all) {
      final leaf = byName[proxy.name];
      if (leaf != null) ordered.add(leaf);
    }
  }
  return AirportSpeedOption(
    id: 'fallback:all',
    label: label.trim().isEmpty ? '当前订阅' : label.trim(),
    proxies: _dedupeProxies(ordered),
  );
}

List<AirportSpeedOption> _mergeSameLabelOptions(
  List<AirportSpeedOption> options,
) {
  final byLabel = <String, List<Proxy>>{};
  final ids = <String, String>{};
  for (final option in options) {
    final cleanLabel = option.label.trim();
    if (cleanLabel.isEmpty) continue;
    ids.putIfAbsent(cleanLabel, () => option.id);
    (byLabel[cleanLabel] ??= <Proxy>[]).addAll(option.proxies);
  }
  return [
    for (final entry in byLabel.entries)
      AirportSpeedOption(
        id: ids[entry.key]!,
        label: entry.key,
        proxies: _dedupeProxies(entry.value),
      ),
  ].where((option) => option.proxies.isNotEmpty).toList();
}

class AirportSpeedStore extends ChangeNotifier {
  List<AirportSpeedOption> options = const [];
  String? selectedId;
  bool loading = false;
  bool sortBySpeed = true;

  void toggleSortBySpeed() {
    sortBySpeed = !sortBySpeed;
    notifyListeners();
  }

  List<Group>? _lastGroups;
  String? _lastSignature;
  int _loadSerial = 0;

  AirportSpeedOption? get selected {
    if (options.isEmpty) return null;
    return options.firstWhereOrNull((option) => option.id == selectedId) ??
        options.first;
  }

  List<Proxy> get selectedProxies => selected?.proxies ?? const [];

  void select(String id) {
    if (selectedId == id) return;
    selectedId = id;
    notifyListeners();
  }

  String signatureOf({
    required List<Group> groups,
    required Profile? profile,
    required List<ExternalProvider> providers,
    List<Profile> allProfiles = const [],
  }) {
    // Counts alone miss same-sized subscription replacements. Selection/now
    // changes are deliberately excluded so automatic picks do not reload catalogs.
    return jsonEncode([
      profile?.id, profile?.label, profile?.lastUpdateDate?.toIso8601String(),
      [for (final member in profile?.bundle?.members ?? <BundleMember>[])
        [member.id, member.prefix]],
      if (profile?.bundle != null)
        [for (final item in allProfiles) [item.id, item.label, item.lastUpdateDate?.toIso8601String()]],
      [for (final provider in providers) if (provider.type == 'Proxy')
        [provider.name, provider.count, provider.updateAt.toIso8601String()]],
      [for (final group in groups) [group.name, group.type.name,
        [for (final proxy in group.all) [proxy.name, proxy.type]]]],
    ]);
  }

  void invalidateConfiguration() {
    _loadSerial++;
    _lastGroups = null;
    _lastSignature = null;
    _inFlightLoad = null;
    _inFlightSignature = null;
    options = const [];
    selectedId = null;
    loading = false;
    notifyListeners();
  }

  Future<void>? _inFlightLoad;
  String? _inFlightSignature;

  Future<void> load({
    required List<Group> groups,
    required Profile? profile,
    required List<Profile> allProfiles,
    required List<ExternalProvider> providers,
    required Future<List<String>> Function(String providerName)
    loadProviderNodes,
    bool force = false,
  }) {
    final signature = signatureOf(
      groups: groups,
      profile: profile,
      providers: providers,
      allProfiles: allProfiles,
    );
    if (!force && _inFlightLoad != null && _inFlightSignature == signature) {
      return _inFlightLoad!;
    }
    if (!force && _lastSignature == signature && _lastGroups != null) {
      return Future<void>.value();
    }
    _lastSignature = signature;
    final serial = ++_loadSerial;
    loading = true;
    notifyListeners();
    late final Future<void> tracked;
    tracked =
        _runLoad(
          serial: serial,
          groups: groups,
          profile: profile,
          allProfiles: allProfiles,
          providers: providers,
          loadProviderNodes: loadProviderNodes,
        ).whenComplete(() {
          if (identical(_inFlightLoad, tracked)) {
            _inFlightLoad = null;
            _inFlightSignature = null;
          }
        });
    _inFlightLoad = tracked;
    _inFlightSignature = signature;
    return tracked;
  }

  Future<void> _runLoad({
    required int serial,
    required List<Group> groups,
    required Profile? profile,
    required List<Profile> allProfiles,
    required List<ExternalProvider> providers,
    required Future<List<String>> Function(String providerName)
    loadProviderNodes,
  }) async {
    final profileLabels = <String, String>{
      for (final item in allProfiles)
        item.id: (item.label ?? '').trim().isNotEmpty
            ? item.label!.trim()
            : item.id,
    };
    try {
      var next = profile?.bundle?.members.isNotEmpty == true
          ? buildBundleAirportOptions(
              groups: groups,
              members: profile!.bundle!.members,
              profileLabels: profileLabels,
            )
          : <AirportSpeedOption>[];
      if (next.isEmpty) {
        final proxyProviders = [
          for (final provider in providers)
            if (provider.type == 'Proxy') provider.name,
        ];
        if (proxyProviders.isNotEmpty) {
          final providerNodes = <String, List<String>>{};
          await Future.wait([
            for (final name in proxyProviders)
              loadProviderNodes(name).then((names) {
                providerNodes[name] = names;
              }, onError: (_) {}),
          ]);
          if (serial != _loadSerial) return;
          next = buildProviderAirportOptions(
            groups: groups,
            providerOrder: proxyProviders,
            providerNodes: providerNodes,
          );
        }
      }
      if (next.isEmpty) {
        final fallback = buildFallbackAirportOption(
          groups: groups,
          label: profile?.label ?? '',
        );
        if (fallback.proxies.isNotEmpty) next = [fallback];
      }
      if (serial != _loadSerial) return;
      _lastGroups = groups;
      options = next;
      if (next.every((option) => option.id != selectedId)) {
        selectedId = next.isEmpty ? null : next.first.id;
      }
    } finally {
      if (serial == _loadSerial) {
        loading = false;
        notifyListeners();
      }
    }
  }

  static Group virtualGroup() => const Group(
    type: GroupType.Selector,
    name: kAirportSpeedTestGroupName,
    icon: '',
  );
}

final airportSpeedStore = AirportSpeedStore();

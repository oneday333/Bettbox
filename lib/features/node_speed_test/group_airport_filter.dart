import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/preferences.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/models/core.dart';
import 'package:bett_box/models/profile.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import 'airport_store.dart';

const _kFilterPrefsKey = 'group_airport_filter_v1';

/// Native Qure Auto.svg icon assigned to hidden url-test auto-select companions.
const kAutoSelectCompanionIcon =
    'https://cdn.jsdelivr.net/gh/appshubcc/Qure_Style_SVG@main/icon/svg/common/Auto.svg';

bool isAutoSelectCompanionGroup(Group group) =>
    group.hidden == true &&
    group.type == GroupType.URLTest &&
    group.autoSelectParent?.isNotEmpty == true;

String groupAirportFilterKey(String? profileId, String groupName) =>
    '${profileId ?? '<none>'}\u0000$groupName';

@immutable
class AirportGroupCandidate {
  const AirportGroupCandidate({
    required this.option,
    required this.inGroupCount,
  });

  final AirportSpeedOption option;
  final int inGroupCount;
}

class GroupAirportFilterStore extends ChangeNotifier {
  GroupAirportFilterStore({this.persist = true, AirportSpeedStore? source})
    : source = source ?? airportSpeedStore {
    this.source.addListener(_handleAirportStoreChanged);
    _syncCatalogIndex(notify: false);
  }

  final bool persist;
  final AirportSpeedStore source;
  final Map<String, List<String>> _selections = <String, List<String>>{};
  final Map<String, _FilterCacheEntry> _cache = <String, _FilterCacheEntry>{};
  Map<String, Set<String>> _proxyToAirports = const {};
  Set<String> _catalogIds = const {};
  Set<String> _autoCompanions = const {};
  int _autoCompanionsVersion = 0;
  int catalogVersion = 0;

  /// Registers hidden auto-select companion names from the raw group list.
  /// Does not notify listeners itself: companion changes only occur together
  /// with a groupsProvider update, which already rebuilds proxy views.
  void updateAutoCompanions(Iterable<Group> groups) {
    final names = <String>{
      for (final group in groups)
        if (isAutoSelectCompanionGroup(group)) group.name,
    };
    if (setEquals(_autoCompanions, names)) return;
    _autoCompanions = names;
    _autoCompanionsVersion++;
    _cache.clear();
  }

  Future<void>? _initFuture;

  Future<void> ensureInitialized() {
    if (!persist) return Future<void>.value();
    return _initFuture ??= _loadFromPrefs();
  }

  Future<void> _loadFromPrefs() async {
    try {
      final prefs = await Preferences().sharedPreferencesCompleter.future;
      final raw = prefs?.getString(_kFilterPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      var changed = false;
      for (final entry in decoded.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || value is! List) continue;
        final ids = [
          for (final item in value)
            if (item is String && item.isNotEmpty) item,
        ];
        if (ids.isEmpty) continue;
        _selections[key] = ids;
        changed = true;
      }
      if (changed) {
        _cache.clear();
        notifyListeners();
      }
    } catch (_) {
      // Ignore unreadable local filter state; groups fall back to showing all.
    }
  }

  Future<void> _saveToPrefs() async {
    if (!persist) return;
    try {
      final prefs = await Preferences().sharedPreferencesCompleter.future;
      await prefs?.setString(_kFilterPrefsKey, jsonEncode(_selections));
    } catch (_) {}
  }

  void _handleAirportStoreChanged() {
    _syncCatalogIndex();
  }

  void _syncCatalogIndex({bool notify = true}) {
    final options = source.options;
    final nextIds = <String>{for (final o in options) o.id};
    final needsRebuild =
        !identical(_lastOptionsRef, options) ||
        !setEquals(nextIds, _catalogIds);
    if (!needsRebuild) return;
    _lastOptionsRef = options;
    final map = <String, Set<String>>{};
    for (final option in options) {
      for (final proxy in option.proxies) {
        if (proxy.name.isEmpty) continue;
        (map[proxy.name] ??= <String>{}).add(option.id);
      }
    }
    _proxyToAirports = map;
    _catalogIds = nextIds;
    catalogVersion++;
    _cache.clear();
    if (notify) notifyListeners();
  }

  List<AirportSpeedOption>? _lastOptionsRef;

  Set<String> rawSelectedIds(String groupName, {String? profileId}) {
    final ids = _selections[groupAirportFilterKey(profileId, groupName)];
    return ids == null ? <String>{} : Set<String>.of(ids);
  }

  Set<String> effectiveSelectedIds(String groupName, {String? profileId}) {
    final raw = rawSelectedIds(groupName, profileId: profileId);
    if (raw.isEmpty || _catalogIds.isEmpty) return const <String>{};
    return raw.where(_catalogIds.contains).toSet();
  }

  bool hasFilter(String groupName, {String? profileId}) =>
      rawSelectedIds(groupName, profileId: profileId).isNotEmpty;

  List<String> selectedLabels(String groupName, {String? profileId}) {
    final active = rawSelectedIds(groupName, profileId: profileId);
    if (active.isEmpty) return const [];
    return [
      for (final option in source.options)
        if (active.contains(option.id)) option.label,
      for (final id in active) if (!_catalogIds.contains(id)) id,
    ];
  }

  int filterSignatureOf(String groupName, {String? profileId}) {
    final raw = _selections[groupAirportFilterKey(profileId, groupName)];
    return Object.hash(
      catalogVersion,
      _autoCompanionsVersion,
      raw?.join('\u0001').hashCode ?? 0,
    );
  }

  List<Proxy> filterProxies(
    String groupName,
    List<Proxy> proxies, {
    String? profileId,
    bool includeAutoCompanion = false,
  }) {
    final pid = profileId;
    final baseKey = groupAirportFilterKey(pid, groupName);
    final key = includeAutoCompanion ? '$baseKey\u0000ui' : baseKey;
    final raw = _selections[baseKey];
    if (raw == null || raw.isEmpty) {
      _cache.remove(key);
      return proxies;
    }
    // Group.all returns a fresh EqualUnmodifiableListView wrapper per access,
    // so compare backing element references instead of list identity.
    final cached = _cache[key];
    if (cached != null &&
        identical(cached.rawRef, raw) &&
        _sameProxyElements(cached.source, proxies)) {
      return cached.result;
    }
    final active = raw.where(_catalogIds.contains).toSet();
    final filtered = <Proxy>[
      for (final proxy in proxies)
        if (_matchesAirports(proxy.name, active) ||
            (includeAutoCompanion && _autoCompanions.contains(proxy.name)))
          proxy,
    ];
    // An explicit selection with no matching nodes is an empty execution pool.
    // Never fall back to other airports; the UI can still show its auto entry.
    final result = filtered;
    _cache[key] = _FilterCacheEntry(proxies, raw, active, result);
    return result;
  }

  bool _matchesAirports(String proxyName, Set<String> activeIds) {
    final owners = _proxyToAirports[proxyName];
    if (owners == null) return false;
    for (final id in activeIds) {
      if (owners.contains(id)) return true;
    }
    return false;
  }

  List<AirportGroupCandidate> candidatesForGroup(List<Proxy> groupProxies) {
    final names = <String>{for (final p in groupProxies) p.name};
    final candidates = <AirportGroupCandidate>[];
    for (final option in source.options) {
      final seen = <String>{};
      var count = 0;
      for (final proxy in option.proxies) {
        if (names.contains(proxy.name) && seen.add(proxy.name)) count++;
      }
      if (count > 0) {
        candidates.add(
          AirportGroupCandidate(option: option, inGroupCount: count),
        );
      }
    }
    return candidates;
  }

  Future<void> ensureCatalogLoaded({
    required List<Group> groups,
    required Profile? profile,
    required List<Profile> allProfiles,
    required List<ExternalProvider> providers,
    bool force = false,
  }) async {
    await ensureInitialized();
    await source.load(
      groups: groups,
      profile: profile,
      allProfiles: allProfiles,
      providers: providers,
      loadProviderNodes: clashCore.getProviderProxies,
      force: force,
    );
    _syncCatalogIndex();
  }

  void setSelectedAirports(
    String groupName,
    Iterable<String> ids, {
    String? profileId,
  }) {
    final pid = profileId;
    final key = groupAirportFilterKey(pid, groupName);
    final wanted = ids.where(_catalogIds.contains).toSet();
    final ordered = [
      for (final option in source.options)
        if (wanted.contains(option.id)) option.id,
    ];
    if (ordered.isEmpty) {
      if (!_selections.containsKey(key)) return;
      _selections.remove(key);
    } else {
      if (listEquals(_selections[key], ordered)) return;
      _selections[key] = ordered;
    }
    _cache.remove(key);
    notifyListeners();
    unawaited(_saveToPrefs());
  }

  void clearFilter(String groupName, {String? profileId}) =>
      setSelectedAirports(groupName, const <String>[], profileId: profileId);

  AirportSpeedOption? optionById(String id) =>
      source.options.firstWhereOrNull((o) => o.id == id);

  @override
  void dispose() {
    source.removeListener(_handleAirportStoreChanged);
    super.dispose();
  }
}

bool _sameProxyElements(List<Proxy> a, List<Proxy> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

class _FilterCacheEntry {
  const _FilterCacheEntry(this.source, this.rawRef, this.ids, this.result);

  final List<Proxy> source;
  final List<String> rawRef;
  final Set<String> ids;
  final List<Proxy> result;
}

final groupAirportFilterStore = GroupAirportFilterStore();

import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/common.dart';
import 'package:bett_box/models/core.dart';
import 'package:bett_box/models/profile.dart';
import 'package:bett_box/services/speed_test_tasks.dart';

import 'airport_store.dart';
import 'group_airport_filter.dart';

typedef AutoSelectSender = Future<void> Function(String payload);

Future<void> _sendAutoSelectTargets(String payload) async {
  final response = await clashCore.clashInterface.toolboxInvoke(
    ActionMethod.syncAutoSelectTargets, data: payload,
  );
  if (response.isEmpty || jsonDecode(response) != true) {
    throw StateError('Auto-select configuration was not applied');
  }
}

/// Generation-bound replay service; it works while the proxy page is unmounted.
class GroupAutoSelectSyncer {
  GroupAutoSelectSyncer({GroupAirportFilterStore? store, AutoSelectSender? send,
    SpeedTestTaskManager? tasks})
      : store = store ?? groupAirportFilterStore,
        send = send ?? _sendAutoSelectTargets,
        tasks = tasks ?? speedTestTasks;

  final GroupAirportFilterStore store;
  final AutoSelectSender send;
  final SpeedTestTaskManager tasks;
  Timer? _timer;
  List<Group> _groups = const [];
  String? _profileId;
  String _generation = '';
  String? _lastSentKey;
  Set<String> _appliedParents = <String>{};
  int _retryCount = 0;
  int _contextSerial = 0;
  bool _inFlight = false;
  bool _pendingDirty = false;

  void invalidate() {
    _contextSerial++;
    _timer?.cancel();
    _groups = const [];
    _lastSentKey = null;
    _appliedParents = <String>{};
    _retryCount = 0;
    _pendingDirty = false;
  }

  void schedule({required List<Group> groups, required String? profileId,
    String? sessionTag, String? configurationGeneration}) {
    final generation = configurationGeneration ?? tasks.configurationGeneration;
    if (generation != _generation || profileId != _profileId) {
      _contextSerial++;
      _generation = generation;
      _lastSentKey = null;
      _appliedParents = <String>{};
      _retryCount = 0;
    }
    _groups = groups;
    _profileId = profileId;
    _timer?.cancel();
    if (!tasks.configurationReady) return;
    _timer = Timer(const Duration(milliseconds: 350), _flush);
  }

  Future<void> flushNow() async { _timer?.cancel(); await _flush(); }

  Future<void> _flush() async {
    if (!tasks.configurationReady || _groups.isEmpty) return;
    if (_inFlight) { _pendingDirty = true; return; }
    final serial = _contextSerial;
    final generation = _generation;
    store.updateAutoCompanions(_groups);
    final set = <String, List<String>>{};
    for (final group in _groups) {
      if (group.name.isEmpty || !store.hasFilter(group.name, profileId: _profileId)) continue;
      final filtered = store.filterProxies(group.name, group.all, profileId: _profileId);
      // Keep an explicit empty pool when a chosen airport lost its last member.
      set[group.name] = [for (final proxy in filtered) proxy.name];
    }
    final reset = [for (final parent in _appliedParents) if (!set.containsKey(parent)) parent];
    final payload = jsonEncode({'set': set, 'reset': reset, 'scope': generation});
    final key = jsonEncode([generation, _profileId, set, reset]);
    if (key == _lastSentKey) return;
    _inFlight = true;
    var ok = false;
    try { await send(payload); ok = true; } catch (_) {
      // A later context/catalog notification or bounded retry will replay it.
    } finally {
      _inFlight = false;
      if (serial == _contextSerial && ok) {
        _lastSentKey = key; _appliedParents = set.keys.toSet(); _retryCount = 0;
      }
    }
    if (_pendingDirty || serial != _contextSerial) {
      _pendingDirty = false; _scheduleInternal(350);
    } else if (!ok && _retryCount < 4) { _retryCount++; _scheduleInternal(2000); }
  }

  void _scheduleInternal(int delayMs) {
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: delayMs), _flush);
  }

  void dispose() { _timer?.cancel(); }
}

final groupAutoSelectSyncer = GroupAutoSelectSyncer();
int _configurationSerial = 0;
String? _catalogGeneration;

/// Call after native groups/scope have been refreshed, and whenever providers
/// or filter selections change. The controller owns this, never a page lifetime.
Future<void> configureGroupAutoSelectSync({
  required List<Group> groups, required Profile? profile,
  required List<Profile> allProfiles, required List<ExternalProvider> providers,
  required String configurationGeneration, required bool coreRunning,
}) async {
  final serial = ++_configurationSerial;
  if (_catalogGeneration != configurationGeneration) {
    _catalogGeneration = configurationGeneration;
    airportSpeedStore.invalidateConfiguration();
    groupAutoSelectSyncer.invalidate();
  }
  if (!coreRunning || !speedTestTasks.configurationReady) {
    groupAutoSelectSyncer.invalidate();
    return;
  }
  await groupAirportFilterStore.ensureCatalogLoaded(
    groups: groups, profile: profile, allProfiles: allProfiles, providers: providers,
  );
  if (serial != _configurationSerial ||
      configurationGeneration != speedTestTasks.configurationGeneration ||
      !speedTestTasks.configurationReady) return;
  groupAutoSelectSyncer.schedule(groups: groups, profileId: profile?.id,
    configurationGeneration: configurationGeneration);
  await groupAutoSelectSyncer.flushNow();
}

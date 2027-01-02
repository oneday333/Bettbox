import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/common.dart';

import 'group_airport_filter.dart';

/// Keeps hidden url-test auto-select companion groups aligned with each policy
/// group's airport filter. Never reloads core config and never runs speed tests.
class GroupAutoSelectSyncer {
  Timer? _timer;
  List<Group>? _groups;
  String? _profileId;
  String _sessionTag = '';
  String? _lastSentKey;
  Set<String> _appliedParents = <String>{};
  int _retryCount = 0;
  bool _inFlight = false;
  bool _pendingDirty = false;

  void schedule({
    required List<Group> groups,
    required String? profileId,
    required String sessionTag,
  }) {
    _groups = groups;
    _profileId = profileId;
    if (sessionTag != _sessionTag) {
      _sessionTag = sessionTag;
      _lastSentKey = null;
      _appliedParents = <String>{};
      _retryCount = 0;
    }
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 350), _flush);
  }

  Future<void> _flush() async {
    if (_inFlight) {
      _pendingDirty = true;
      return;
    }
    final groups = _groups;
    if (groups == null || groups.isEmpty) return;
    groupAirportFilterStore.updateAutoCompanions(groups);
    final profileId = _profileId;

    final set = <String, List<String>>{};
    for (final group in groups) {
      if (group.name.isEmpty || group.all.isEmpty) continue;
      if (!groupAirportFilterStore.hasFilter(
        group.name,
        profileId: profileId,
      )) {
        continue;
      }
      final filtered = groupAirportFilterStore.filterProxies(
        group.name,
        group.all,
        profileId: profileId,
      );
      set[group.name] = [for (final proxy in filtered) proxy.name];
    }
    final reset = [
      for (final parent in _appliedParents)
        if (!set.containsKey(parent)) parent,
    ];

    final payload = json.encode({'set': set, 'reset': reset});
    final key = '$_sessionTag\u0000${profileId ?? ''}\u0000$payload';
    if (key == _lastSentKey) return;

    _inFlight = true;
    var ok = false;
    try {
      await clashCore.clashInterface.toolboxInvoke(
        ActionMethod.syncAutoSelectTargets,
        data: payload,
      );
      ok = true;
    } catch (_) {
      // Core may still be starting; keep _lastSentKey unset so a later trigger retries.
    } finally {
      _inFlight = false;
      if (ok) {
        _lastSentKey = key;
        _appliedParents = set.keys.toSet();
        _retryCount = 0;
      }
    }

    if (_pendingDirty) {
      _pendingDirty = false;
      _scheduleInternal(350);
    } else if (!ok && _retryCount < 4) {
      _retryCount++;
      _scheduleInternal(2000);
    }
  }

  void _scheduleInternal(int delayMs) {
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: delayMs), _flush);
  }
}

final groupAutoSelectSyncer = GroupAutoSelectSyncer();

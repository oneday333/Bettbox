import 'dart:async';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

bool get _isFilterZh => Intl.getCurrentLocale().startsWith('zh');

Future<void> showGroupAirportFilterSheet(
  BuildContext context, {
  required String groupName,
}) {
  return showSheet(
    context: context,
    props: const SheetProps(expandable: false),
    builder: (sheetContext, type) => AdaptiveSheetScaffold(
      type: type,
      title: _isFilterZh ? '选择机场 · $groupName' : 'Airports · $groupName',
      body: GroupAirportFilterSheetBody(groupName: groupName),
    ),
  );
}

class GroupAirportFilterIconButton extends ConsumerWidget {
  const GroupAirportFilterIconButton({
    super.key,
    required this.groupName,
    this.inAppBar = false,
  });

  final String groupName;
  final bool inAppBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (groupName == kAirportSpeedTestGroupName) return const SizedBox.shrink();
    final profileId = ref.watch(currentProfileIdProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([
        groupAirportFilterStore,
        airportSpeedStore,
      ]),
      builder: (context, _) {
        final active = groupAirportFilterStore.hasFilter(
          groupName,
          profileId: profileId,
        );
        final tooltip = _isFilterZh
            ? (active ? '编辑机场筛选（已筛选）' : '选择对应机场（二次编辑）')
            : 'Select airports';
        final icon = Icon(
          active ? Icons.filter_alt : Icons.filter_alt_outlined,
          color: active ? context.colorScheme.primary : null,
        );
        if (inAppBar) {
          return IconButton(
            onPressed: () =>
                showGroupAirportFilterSheet(context, groupName: groupName),
            icon: icon,
            tooltip: tooltip,
          );
        }
        return SizedBox.square(
          dimension: 36,
          child: IconButton(
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            icon: icon,
            onPressed: () =>
                showGroupAirportFilterSheet(context, groupName: groupName),
            tooltip: tooltip,
          ),
        );
      },
    );
  }
}

class GroupAirportFilterAppBarButton extends ConsumerWidget {
  const GroupAirportFilterAppBarButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentGroupName = ref.watch(
      proxiesTabStateProvider.select((state) => state.currentGroupName),
    );
    if (currentGroupName == null ||
        currentGroupName.isEmpty ||
        currentGroupName == kAirportSpeedTestGroupName) {
      return const SizedBox.shrink();
    }
    return GroupAirportFilterIconButton(
      groupName: currentGroupName,
      inAppBar: true,
    );
  }
}

class GroupAirportFilterBanner extends ConsumerWidget {
  const GroupAirportFilterBanner({
    super.key,
    required this.groupName,
    required this.shownCount,
  });

  final String groupName;
  final int shownCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileId = ref.watch(currentProfileIdProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([
        groupAirportFilterStore,
        airportSpeedStore,
      ]),
      builder: (context, _) {
        if (!groupAirportFilterStore.hasFilter(
          groupName,
          profileId: profileId,
        )) {
          return const SizedBox.shrink();
        }
        final labels = groupAirportFilterStore.selectedLabels(
          groupName,
          profileId: profileId,
        );
        final text = labels.length <= 2
            ? labels.join('、')
            : '${labels.take(2).join('、')} +${labels.length - 2}';
        final scheme = context.colorScheme;
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.primary.withValues(alpha: 0.22),
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.filter_alt, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _isFilterZh
                      ? '机场筛选：$text（显示 $shownCount 个）'
                      : 'Airports: $text ($shownCount)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.labelMedium?.copyWith(
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => showGroupAirportFilterSheet(
                  context,
                  groupName: groupName,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    _isFilterZh ? '编辑' : 'Edit',
                    style: TextStyle(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => groupAirportFilterStore.clearFilter(
                  groupName,
                  profileId: profileId,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    size: 16,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class GroupAirportFilterSheetBody extends ConsumerStatefulWidget {
  const GroupAirportFilterSheetBody({
    super.key,
    required this.groupName,
  });

  final String groupName;

  @override
  ConsumerState<GroupAirportFilterSheetBody> createState() =>
      _GroupAirportFilterSheetBodyState();
}

class _GroupAirportFilterSheetBodyState
    extends ConsumerState<GroupAirportFilterSheetBody> {
  late Set<String> _draft;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _draft = groupAirportFilterStore.rawSelectedIds(
      widget.groupName,
      profileId: ref.read(currentProfileIdProvider),
    );
    airportSpeedStore.addListener(_onAirportStoreChanged);
    unawaited(_load());
  }

  void _onAirportStoreChanged() {
    if (mounted && !_loading) setState(() {});
  }

  @override
  void dispose() {
    airportSpeedStore.removeListener(_onAirportStoreChanged);
    super.dispose();
  }

  Future<void> _load() async {
    final profileId = ref.read(currentProfileIdProvider);
    try {
      await groupAirportFilterStore.ensureCatalogLoaded(
        groups: ref.read(groupsProvider),
        profile: ref.read(currentProfileProvider),
        allProfiles: ref.read(profilesProvider),
        providers: ref.read(providersProvider),
      );
    } catch (_) {
      // Keep existing in-memory airport catalog on failure.
    }
    if (!mounted) return;
    final stored = groupAirportFilterStore.rawSelectedIds(
      widget.groupName,
      profileId: profileId,
    );
    setState(() {
      _draft = stored;
      _loading = false;
    });
  }

  void _toggle(String id) {
    setState(() {
      if (_draft.contains(id)) {
        _draft.remove(id);
      } else if (_draft.isEmpty) {
        _draft = {id};
      } else {
        _draft.add(id);
      }
    });
  }

  void _apply() {
    final profileId = ref.read(currentProfileIdProvider);
    groupAirportFilterStore.setSelectedAirports(
      widget.groupName,
      _draft,
      profileId: profileId,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(groupsProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    final group = groups.firstWhereOrNull((g) => g.name == widget.groupName);
    final groupProxies = group?.all ?? const <Proxy>[];
    final candidates = groupAirportFilterStore.candidatesForGroup(groupProxies);
    final scheme = context.colorScheme;
    final textTheme = context.textTheme;

    return Column(
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isFilterZh
                    ? '策略组与机场解耦：勾选此策略组要包含的机场。应用后组内显示、测延迟、测网速都只针对选中机场的节点；不勾选任何机场即显示全部。'
                    : 'Filter this strategy group by airport source. Empty selection shows all nodes.',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _draft.isEmpty
                          ? (_isFilterZh
                                ? '当前：全部机场（未筛选）'
                                : 'Current: all airports')
                          : (_isFilterZh
                                ? '已勾选 ${_draft.length} 个机场'
                                : '${_draft.length} selected'),
                      style: textTheme.labelLarge?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (_draft.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _draft.clear()),
                      child: Text(_isFilterZh ? '恢复全部' : 'Reset all'),
                    ),
                  TextButton(
                    onPressed: candidates.isEmpty
                        ? null
                        : () => setState(() {
                            _draft = {
                              for (final c in candidates) c.option.id,
                            };
                          }),
                    child: Text(_isFilterZh ? '全选' : 'Select all'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: !_loading && candidates.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _isFilterZh
                          ? '未在该策略组中识别出分机场命名的节点（可能是单机场订阅或自定义节点）。'
                          : 'No airport-tagged nodes found in this group.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    16 + MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: candidates.length,
                  itemBuilder: (context, index) {
                    final candidate = candidates[index];
                    final option = candidate.option;
                    final checked = _draft.contains(option.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CommonCard(
                        radius: 18,
                        type: CommonCardType.filled,
                        onPressed: () => _toggle(option.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                checked
                                    ? Icons.check_circle
                                    : Icons.circle_outlined,
                                color: checked
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant.withValues(
                                        alpha: 0.5,
                                      ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      option.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _isFilterZh
                                          ? '本组内 ${candidate.inGroupCount} 个节点 · 该机场共 ${option.count} 个节点'
                                          : '${candidate.inGroupCount} in group · ${option.count} total',
                                      style: textTheme.labelSmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      groupAirportFilterStore.clearFilter(
                        widget.groupName,
                        profileId: profileId,
                      );
                      Navigator.of(context).pop();
                    },
                    child: Text(_isFilterZh ? '清除筛选' : 'Clear filter'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _apply,
                    child: Text(_isFilterZh ? '应用' : 'Apply'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}


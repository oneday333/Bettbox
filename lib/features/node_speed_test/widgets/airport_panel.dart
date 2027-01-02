import 'dart:async';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/views/proxies/card.dart';
import 'package:bett_box/views/proxies/common.dart' show getItemHeight;
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

bool get _isZh => Intl.getCurrentLocale().startsWith('zh');

String airportAutoTestHint() =>
    _isZh ? '选择机场后自动测速 3 秒并按速度排序' : 'Select an airport to test for 3s and sort';

String airportBatchActionText(bool running) =>
    running ? (_isZh ? '取消测速' : 'Cancel') : (_isZh ? '测本机场' : 'Test airport');

class AirportSelectorBar extends ConsumerStatefulWidget {
  const AirportSelectorBar({super.key, this.horizontalMargin = 16});

  final double horizontalMargin;

  @override
  ConsumerState<AirportSelectorBar> createState() => _AirportSelectorBarState();
}

class _AirportSelectorBarState extends ConsumerState<AirportSelectorBar> {
  String? _lastLoadKey;

  void _scheduleLoad({
    required List<Group> groups,
    required Profile? profile,
    required List<Profile> allProfiles,
    required List<ExternalProvider> providers,
  }) {
    final key = airportSpeedStore.signatureOf(
      groups: groups,
      profile: profile,
      providers: providers,
      allProfiles: allProfiles,
    );
    if (key == _lastLoadKey) return;
    _lastLoadKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        airportSpeedStore.load(
          groups: groups,
          profile: profile,
          allProfiles: allProfiles,
          providers: providers,
          loadProviderNodes: clashCore.getProviderProxies,
        ),
      );
    });
  }

  Future<void> _selectAirport(AirportSpeedOption option) async {
    airportSpeedStore.select(option.id);
    await nodeSpeedTestCoordinator.testGroupSpeed(
      option.proxies,
      groupName: kAirportSpeedTestGroupName,
      interrupt: true,
    );
  }

  void _startOrCancelSelected() {
    if (nodeSpeedTestCoordinator.isTestingGroup(kAirportSpeedTestGroupName)) {
      unawaited(nodeSpeedTestCoordinator.cancel());
      return;
    }
    final proxies = airportSpeedStore.selectedProxies;
    if (proxies.isEmpty) return;
    unawaited(
      nodeSpeedTestCoordinator.testGroupSpeed(
        proxies,
        groupName: kAirportSpeedTestGroupName,
        interrupt: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(groupsProvider);
    final profile = ref.watch(currentProfileProvider);
    final allProfiles = ref.watch(profilesProvider);
    final providers = ref.watch(providersProvider);
    _scheduleLoad(
      groups: groups,
      profile: profile,
      allProfiles: allProfiles,
      providers: providers,
    );

    final scheme = context.colorScheme;
    final textTheme = context.textTheme;
    final cs = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: Listenable.merge([
        airportSpeedStore,
        nodeSpeedTestCoordinator,
      ]),
      builder: (context, _) {
        final store = airportSpeedStore;
        final selected = store.selected;
        final groupTesting = nodeSpeedTestCoordinator.isTestingGroup(
          kAirportSpeedTestGroupName,
        );
        final anyBatchRunning = nodeSpeedTestCoordinator.isBatchRunning;
        final csColor = cs.primary;

        return Container(
          margin: EdgeInsets.symmetric(horizontal: widget.horizontalMargin),
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                scheme.surface.withValues(alpha: 0.80),
                scheme.surfaceContainerLow.withValues(alpha: 0.72),
              ],
            ),
            border: Border.all(color: csColor.withValues(alpha: 0.16)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 20, color: csColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _isZh ? '机场测速（3 秒 / 节点）' : 'Airport speed test (3s)',
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Tooltip(
                    message: _isZh ? '按下载速度排序' : 'Sort by speed',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: store.toggleSortBySpeed,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              store.sortBySpeed
                                  ? Icons.arrow_downward_rounded
                                  : Icons.sort_rounded,
                              size: 16,
                              color: store.sortBySpeed
                                  ? csColor
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              _isZh ? '速度' : 'Speed',
                              style: textTheme.labelMedium?.copyWith(
                                color: store.sortBySpeed
                                    ? csColor
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonalIcon(
                    onPressed: _startOrCancelSelected,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      groupTesting ? Icons.close_rounded : Icons.speed_rounded,
                      size: 16,
                    ),
                    label: Text(
                      airportBatchActionText(groupTesting),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (store.loading) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  minHeight: 2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ],
              const SizedBox(height: 10),
              if (store.options.isEmpty && !store.loading)
                Text(
                  airportAutoTestHint(),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else ...[
                Text(
                  store.options.length > 1
                      ? (_isZh
                            ? '点下方机场名称切换测速（✓ 为当前选中）'
                            : 'Tap an airport below to switch (✓ selected)')
                      : (_isZh
                            ? '当前机场节点如下，点“测本机场”或点胶囊重测'
                            : 'Tap the pill or button to retest'),
                  style: textTheme.labelMedium?.copyWith(
                    color: csColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in store.options)
                      _AirportPill(
                        option: option,
                        selected: selected?.id == option.id,
                        onTap: () => _selectAirport(option),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Text(
                anyBatchRunning && groupTesting
                    ? '${selected?.label ?? ''}  ·  '
                          '${nodeSpeedTestCoordinator.doneCount}/'
                          '${nodeSpeedTestCoordinator.totalCount}  ·  '
                          '(${nodeSpeedTestDurationSeconds}s/node)'
                    : '${selected?.count ?? 0} ${_isZh ? '个节点' : 'nodes'}  ·  '
                          '3s  ·  ${_isZh ? '点卡片单测' : 'Tap card to test'}',
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AirportPill extends StatelessWidget {
  const _AirportPill({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AirportSpeedOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final cs = Theme.of(context).colorScheme;
    final primary = cs.primary;
    return Material(
      color: selected
          ? primary.withValues(alpha: 0.16)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.62),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? primary.withValues(alpha: 0.55)
                  : Colors.white.withValues(alpha: 0.28),
              width: selected ? 1.2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Icon(Icons.check_circle_rounded, size: 15, color: primary),
                const SizedBox(width: 4),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.labelMedium?.copyWith(
                    color: selected ? primary : scheme.onSurface,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '${option.count}',
                style: context.textTheme.labelSmall?.copyWith(
                  color: selected ? primary : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Grid sliver for the selected airport. Reorders only when the airport
/// changes, sort mode toggles, or a node finishes testing (doneCount change),
/// never on per-tick download progress callbacks.
class AirportNodesSliver extends StatefulWidget {
  const AirportNodesSliver({
    super.key,
    required this.columns,
    required this.cardType,
    this.horizontalPadding = 16,
  });

  final int columns;
  final ProxyCardType cardType;
  final double horizontalPadding;

  @override
  State<AirportNodesSliver> createState() => _AirportNodesSliverState();
}

class _AirportNodesSliverState extends State<AirportNodesSliver> {
  List<Proxy> _ordered = const [];
  String? _orderKey;

  List<Proxy> _computeOrdered(List<Proxy> source) {
    final proxies = [...source];
    if (airportSpeedStore.sortBySpeed) {
      proxies.sort((a, b) {
        final sa = nodeSpeedTestCoordinator.valueOf(a.name);
        final sb = nodeSpeedTestCoordinator.valueOf(b.name);
        // Nodes still testing stay above idle ones; finished speeds sort desc.
        if (sa.isTesting && !sb.isTesting && sb.bps <= 0) return -1;
        if (sb.isTesting && !sa.isTesting && sa.bps <= 0) return 1;
        if (sa.bps <= 0 && sb.bps <= 0) return 0;
        if (sa.bps <= 0) return 1;
        if (sb.bps <= 0) return -1;
        return sb.bps.compareTo(sa.bps);
      });
    }
    return proxies;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        airportSpeedStore,
        nodeSpeedTestCoordinator,
      ]),
      builder: (context, _) {
        final store = airportSpeedStore;
        final proxies = store.selectedProxies;
        final key =
            '${store.selectedId}|${store.sortBySpeed}|'
            '${nodeSpeedTestCoordinator.doneCount}|'
            '${nodeSpeedTestCoordinator.isRunning}|'
            '${proxies.length}|${identityHashCode(proxies)}';
        if (key != _orderKey) {
          _orderKey = key;
          _ordered = _computeOrdered(proxies);
        }
        final items = _ordered;
        if (store.loading || items.isEmpty) {
          return SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                widget.horizontalPadding + 8,
                16,
                widget.horizontalPadding + 8,
                24,
              ),
              child: Text(
                store.loading
                    ? (_isZh ? '正在加载机场节点…' : 'Loading nodes…')
                    : (_isZh ? '未找到可测速的机场节点' : 'No nodes found'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          );
        }
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: widget.columns < 1 ? 1 : widget.columns,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              mainAxisExtent: getItemHeight(widget.cardType),
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final proxy = items[index];
              return ProxyCard(
                key: ValueKey('speed_${proxy.name}'),
                proxy: proxy,
                groupName: kAirportSpeedTestGroupName,
                groupType: GroupType.Selector,
                testUrl: null,
                type: widget.cardType,
                speedTestOnly: true,
              );
            },
          ),
        );
      },
    );
  }
}

class AirportSpeedTestPanel extends ConsumerWidget {
  const AirportSpeedTestPanel({
    super.key,
    required this.columns,
    required this.cardType,
  });

  final int columns;
  final ProxyCardType cardType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isMobileView = ref.watch(isMobileViewProvider);
    final baseBottom = isMobileView
        ? 88.0 + getFloatingBottomBarReserveHeight(context)
        : 32.0;
    return Align(
      alignment: Alignment.topCenter,
      child: CommonScrollBar(
        controller: null,
        child: CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(250),
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            SliverToBoxAdapter(child: AirportSelectorBar()),
            const SliverToBoxAdapter(child: SizedBox(height: 10)),
            AirportNodesSliver(columns: columns, cardType: cardType),
            SliverToBoxAdapter(child: SizedBox(height: baseBottom)),
          ],
        ),
      ),
    );
  }
}

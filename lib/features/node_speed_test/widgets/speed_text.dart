import 'package:bett_box/customization/build_config.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/state.dart';
import 'package:material_ui/material_ui.dart';

class ProxySpeedText extends StatelessWidget {
  final Proxy proxy;
  final bool alwaysShowAction;

  const ProxySpeedText({
    super.key,
    required this.proxy,
    this.alwaysShowAction = false,
  });

  bool get _isNonTestable {
    return switch (proxy.name.toUpperCase()) {
      'REJECT' || 'REJECT-DROP' || 'PASS' => true,
      _ => proxy.type.toUpperCase() == 'REMATCH',
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!CustomBuild.nodeSpeedTestEnabled) return const SizedBox.shrink();
    if (_isNonTestable) return const SizedBox.shrink();
    final labelSmallHeight = globalState.measure.labelSmallHeight;
    return ListenableBuilder(
      listenable: nodeSpeedTestCoordinator,
      builder: (context, _) {
        final value = nodeSpeedTestCoordinator.valueOf(proxy.name);
        if (value.status == NodeSpeedTestStatus.idle && !alwaysShowAction) {
          return const SizedBox.shrink();
        }
        if (value.status == NodeSpeedTestStatus.idle) {
          return Padding(
            padding: const EdgeInsets.only(right: 6),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => nodeSpeedTestCoordinator.testSingleProxy(proxy),
              child: Tooltip(
                message: appLocalizations.speedTest,
                child: SizedBox.square(
                  dimension: labelSmallHeight,
                  child: Icon(
                    Icons.speed_rounded,
                    size: labelSmallHeight - 2,
                    color: context.colorScheme.primary.withValues(alpha: 0.75),
                  ),
                ),
              ),
            ),
          );
        }
        Widget child;
        if (value.status == NodeSpeedTestStatus.testing && value.bps <= 0) {
          child = SizedBox.square(
            dimension: labelSmallHeight - 3,
            child: const CircularProgressIndicator(strokeWidth: 1.6),
          );
        } else if ((value.status == NodeSpeedTestStatus.done ||
                value.status == NodeSpeedTestStatus.testing) &&
            value.bps > 0) {
          child = Text(
            formatNodeSpeedBps(value.bps),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: value.status == NodeSpeedTestStatus.testing
                  ? context.colorScheme.tertiary
                  : context.colorScheme.primary,
            ),
          );
        } else {
          child = Text(
            '×',
            style: context.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: context.colorScheme.error,
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => value.isTesting
                ? nodeSpeedTestCoordinator.cancel()
                : nodeSpeedTestCoordinator.testSingleProxy(proxy),
            child: Tooltip(
              message: value.isTesting
                  ? appLocalizations.cancel
                  : value.bps > 0
                  ? formatNodeSpeedFull(value.bps)
                  : appLocalizations.speedTest,
              child: SizedBox(
                height: labelSmallHeight,
                child: Align(alignment: Alignment.center, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

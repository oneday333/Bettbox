import 'package:bett_box/common/common.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';

class GroupSpeedTestButton extends StatelessWidget {
  final String groupName;
  final Future<void> Function() onPressed;
  final bool extended;

  const GroupSpeedTestButton.icon({
    super.key,
    required this.groupName,
    required this.onPressed,
  }) : extended = false;

  const GroupSpeedTestButton.fab({
    super.key,
    required this.groupName,
    required this.onPressed,
  }) : extended = true;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: nodeSpeedTestCoordinator,
      builder: (context, _) {
        final isBatchRunning = nodeSpeedTestCoordinator.isBatchRunning;
        final isTestingThisGroup = nodeSpeedTestCoordinator.isTestingGroup(
          groupName,
        );
        final enabled = !isBatchRunning && groupName.isNotEmpty;

        if (!extended) {
          return PressScale(
            enabled: enabled,
            child: SizedBox(
              width: 44,
              height: 36,
              child: IconButton(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                icon: isTestingThisGroup
                    ? const RepaintBoundary(
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : Icon(context.resolveIcon(Icons.speed_rounded)),
                onPressed: enabled ? () => onPressed() : null,
                tooltip: appLocalizations.speedTest,
              ),
            ),
          );
        }

        return WallpaperFab(
          child: FloatingActionButton.extended(
            heroTag: null,
            onPressed: enabled ? () => onPressed() : null,
            icon: isTestingThisGroup
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: FloatingActionButtonTheme.of(
                        context,
                      ).foregroundColor,
                    ),
                  )
                : Icon(context.resolveIcon(Icons.speed_rounded)),
            label: Text(appLocalizations.speedTest),
          ),
        );
      },
    );
  }
}

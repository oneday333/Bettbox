import 'package:bett_box/customization/build_config.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/services/speed_test_tasks.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:bett_box/state.dart';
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
    if (!CustomBuild.nodeSpeedTestEnabled) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([nodeSpeedTestCoordinator, speedTestTasks]),
      builder: (context, _) {
        final isExternalBusy =
            speedTestTasks.isBusy && !nodeSpeedTestCoordinator.isRunning;
        final isTestingThisGroup = nodeSpeedTestCoordinator.isTestingGroup(
          groupName,
        );
        final enabled = groupName.isNotEmpty;
        Future<void> handlePress() async {
          if (isTestingThisGroup) {
            await nodeSpeedTestCoordinator.cancel();
            return;
          }
          if (isExternalBusy) {
            globalState.showNotifier(speedTestBusyText);
            return;
          }
          await onPressed();
        }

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
                onPressed: enabled ? handlePress : null,
                tooltip: isTestingThisGroup
                    ? '${nodeSpeedTestCoordinator.doneCount}/${nodeSpeedTestCoordinator.totalCount} · ${appLocalizations.cancel}'
                    : appLocalizations.speedTest,
              ),
            ),
          );
        }

        return WallpaperFab(
          child: FloatingActionButton.extended(
            heroTag: null,
            onPressed: enabled ? handlePress : null,
            icon: isTestingThisGroup
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: FloatingActionButtonTheme.of(context)
                          .foregroundColor,
                    ),
                  )
                : Icon(context.resolveIcon(Icons.speed_rounded)),
            label: Text(
              isTestingThisGroup
                  ? '${nodeSpeedTestCoordinator.doneCount}/${nodeSpeedTestCoordinator.totalCount} · ${appLocalizations.cancel}'
                  : appLocalizations.speedTest,
            ),
          ),
        );
      },
    );
  }
}

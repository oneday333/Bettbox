import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Switches the proxy list sorting to download speed descending after a group
/// batch speed test completes. Unmeasured nodes keep their relative order last.
void applyDownloadSpeedSort(WidgetRef ref) {
  if (ref.read(proxiesStyleSettingProvider).sortType ==
      ProxiesSortType.downloadSpeed) {
    return;
  }
  ref
      .read(proxiesStyleSettingProvider.notifier)
      .updateState(
        (state) => state.copyWith(sortType: ProxiesSortType.downloadSpeed),
      );
}

import '../customization/build_config.dart';

const _useDevIdentity = bool.fromEnvironment('APP_DEV');
const _useStandardBuild = bool.fromEnvironment('APP_STANDARD');

class AppIdentity {
  static const isDev = _useDevIdentity;
  static const isStandard = _useStandardBuild;

  static const productName = 'Bettbox';
  static const devSuffix = 'Dev';
  static const packageId = CustomBuild.applicationId;

  static const compactName = isDev ? '$productName$devSuffix' : productName;
  static const displayName = isDev ? '$productName Dev' : CustomBuild.appName;
  static const mainExecutableName = productName;
  static const coreExecutableName = '${compactName}Core';
  static const dataDirName = compactName;
  static const tunDeviceName = compactName;
}

class WindowsHelperIdentity {
  static const serviceName = '${AppIdentity.compactName}HelperService';
  static const pipeName = '\\\\.\\pipe\\${AppIdentity.compactName}.Helper';
}

/// Custom releases use their own version and checksum protocol. The inherited
/// updater must remain disabled until that protocol is implemented end to end.
class AppUpdatePolicy {
  static const enabled = CustomBuild.inAppUpdatesEnabled;
  static const repository = CustomBuild.updateRepository;
  static const releasesUrl = 'https://github.com/$repository/releases';

  static void requireEnabled({String locale = 'en'}) {
    if (enabled) return;
    throw InAppUpdatesDisabled(
      locale.toLowerCase().startsWith('zh')
          ? '此定制版本请从 Vela 发布页手动下载更新：$releasesUrl'
          : 'Download updates for this custom build manually from the Vela releases page: $releasesUrl',
    );
  }
}

class InAppUpdatesDisabled implements Exception {
  const InAppUpdatesDisabled(this.message);
  final String message;

  @override
  String toString() => message;
}

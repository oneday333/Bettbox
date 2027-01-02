import 'dart:io';

import 'package:bett_box/common/identity.dart';
import 'package:bett_box/common/request.dart';
import 'package:bett_box/common/updater.dart';
import 'package:flutter_test/flutter_test.dart';

class _RejectNetwork extends HttpOverrides {
  int connections = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    connections++;
    throw StateError('The custom update policy must reject before networking');
  }
}

void main() {
  test('custom builds direct manual updates to their own releases', () {
    expect(AppIdentity.packageId, 'com.appshub.bettbox.custom');
    expect(AppIdentity.displayName, 'Vela');
    expect(AppUpdatePolicy.enabled, isFalse);
    expect(AppUpdatePolicy.repository, 'oneday333/Bettbox');
    expect(
      AppUpdatePolicy.releasesUrl,
      'https://github.com/oneday333/Bettbox/releases',
    );
    expect(AppUpdater().isSupported, isFalse);
    expect(
      AppUpdater().releaseTagUrl('v1.20.7'),
      AppUpdatePolicy.releasesUrl,
    );
  });

  test('manual check explains disabled updates before any network request', () async {
    final network = _RejectNetwork();
    await HttpOverrides.runZoned(() async {
      await expectLater(
        Request().checkForUpdate(),
        throwsA(isA<InAppUpdatesDisabled>()),
      );
    }, createHttpClient: network.createHttpClient);
    expect(network.connections, 0);
    expect(
      () => AppUpdatePolicy.requireEnabled(locale: 'zh_CN'),
      throwsA(isA<InAppUpdatesDisabled>().having(
        (error) => error.message,
        'message',
        contains('手动下载更新'),
      )),
    );
  });

  test('cached official downloads cannot bypass the disabled installer', () async {
    final network = _RejectNetwork();
    await HttpOverrides.runZoned(() async {
      await expectLater(
        AppUpdater().download('v1.20.7', (_) {}),
        throwsA(isA<InAppUpdatesDisabled>()),
      );
      await expectLater(
        AppUpdater().install('v1.20.7', File('unused-official-installer.exe')),
        throwsA(isA<InAppUpdatesDisabled>()),
      );
    }, createHttpClient: network.createHttpClient);
    expect(network.connections, 0);
  });
}

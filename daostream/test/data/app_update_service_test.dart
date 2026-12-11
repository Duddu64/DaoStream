import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/data/services/app_update_platform.dart';
import 'package:daostream/data/services/app_update_service.dart';
import 'package:daostream/presentation/controllers/update_controller.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/widgets/update_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AppConfig _testConfig() => AppConfig.fromValues(
  envName: 'prod',
  updateGithubRepo: 'Duddu64/DaoStream',
);

void main() {
  test('AppSemver parses and compares semantic versions accurately', () {
    final v010 = AppSemver.tryParse('0.1.0+1')!;
    final v020 = AppSemver.tryParse('v0.2.0')!;
    final v020Beta = AppSemver.tryParse('v0.2.0-beta.1')!;
    final v010Build2 = AppSemver.tryParse('0.1.0+2')!;

    expect(v020.isNewerThan(v010), isTrue);
    expect(v010.isNewerThan(v020), isFalse);
    expect(v020.isNewerThan(v020Beta), isTrue);
    expect(v020Beta.isNewerThan(v010), isTrue);
    expect(v010Build2.isNewerThan(v010), isTrue);
  });

  test(
    'AppUpdateService checks GitHub Releases, parses SHA256SUMS, and verifies downloaded file',
    () async {
      final fakeApkBytes = utf8.encode('FAKE-DAOSTREAM-APK-BINARY-V020');
      final expectedHash = sha256.convert(fakeApkBytes).toString();

      final mockClient = MockClient.streaming((request, _) async {
        if (request.url.path == '/repos/Duddu64/DaoStream/releases/latest') {
          final jsonBody = utf8.encode(
            jsonEncode({
              'tag_name': 'v0.2.0',
              'name': 'DaoStream v0.2.0',
              'body': '- Leitor estilo Kotatsu\n- Theme Factory',
              'html_url': 'https://github.com/Duddu64/DaoStream/releases/tag/v0.2.0',
              'published_at': '2026-12-11T12:00:00Z',
              'assets': [
                {
                  'name': 'daostream-v0.2.0-android.apk',
                  'size': fakeApkBytes.length,
                  'browser_download_url':
                      'https://github.com/Duddu64/DaoStream/releases/download/v0.2.0/daostream-v0.2.0-android.apk',
                },
                {
                  'name': 'SHA256SUMS.txt',
                  'size': 120,
                  'browser_download_url':
                      'https://github.com/Duddu64/DaoStream/releases/download/v0.2.0/SHA256SUMS.txt',
                },
              ],
            }),
          );
          return http.StreamedResponse(
            Stream.value(jsonBody),
            200,
            contentLength: jsonBody.length,
          );
        }

        if (request.url.path.endsWith('/SHA256SUMS.txt')) {
          final sums = utf8.encode(
            '$expectedHash  daostream-v0.2.0-android.apk\n',
          );
          return http.StreamedResponse(
            Stream.value(sums),
            200,
            contentLength: sums.length,
          );
        }

        if (request.url.path.endsWith('/daostream-v0.2.0-android.apk')) {
          return http.StreamedResponse(
            Stream.value(fakeApkBytes),
            200,
            contentLength: fakeApkBytes.length,
          );
        }

        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final service = AppUpdateService(
        config: _testConfig(),
        client: mockClient,
        platform: UpdatePlatformKind.android,
        readInstalledVersion: () async =>
            const InstalledAppVersion(versionName: '0.1.0', buildNumber: 1),
      );

      final check = await service.checkForUpdates();
      expect(check.hasUpdate, isTrue);
      expect(check.latestRelease, isNotNull);
      expect(check.latestRelease!.tagName, 'v0.2.0');
      expect(check.latestRelease!.assetName, 'daostream-v0.2.0-android.apk');
      expect(check.latestRelease!.expectedSha256, expectedHash);

      var lastReceived = 0;
      final downloadedPath = await service.downloadUpdate(
        release: check.latestRelease!,
        onProgress: (received, total) => lastReceived = received,
      );
      expect(lastReceived, fakeApkBytes.length);
      final file = File(downloadedPath);
      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), fakeApkBytes);
      await file.delete();

      // Verifica rejeição em caso de SHA-256 adulterado.
      final tamperedRelease = AppReleaseInfo(
        tagName: 'v0.2.0',
        version: check.latestRelease!.version,
        title: check.latestRelease!.title,
        changelog: check.latestRelease!.changelog,
        releasePageUrl: check.latestRelease!.releasePageUrl,
        assetName: check.latestRelease!.assetName,
        assetDownloadUrl: check.latestRelease!.assetDownloadUrl,
        expectedSha256: '0' * 64,
      );
      expect(
        () => service.downloadUpdate(release: tamperedRelease),
        throwsA(isA<FormatException>()),
      );
    },
  );

  testWidgets(
    'UpdateAvailableBanner appears for new release, opens UpdateDialog, and can be dismissed',
    (tester) async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/repos/Duddu64/DaoStream/releases/latest') {
          return http.Response(
            jsonEncode({
              'tag_name': 'v0.2.0',
              'name': 'DaoStream v0.2.0',
              'body': 'sha256: ${'a' * 64}\n- Novo leitor estilo Kotatsu',
              'html_url':
                  'https://github.com/Duddu64/DaoStream/releases/tag/v0.2.0',
              'assets': [
                {
                  'name': 'daostream-v0.2.0-android.apk',
                  'size': 52428800,
                  'browser_download_url':
                      'https://github.com/Duddu64/DaoStream/releases/download/v0.2.0/daostream-v0.2.0-android.apk',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final service = AppUpdateService(
        config: _testConfig(),
        client: mockClient,
        platform: UpdatePlatformKind.android,
        readInstalledVersion: () async =>
            const InstalledAppVersion(versionName: '0.1.0', buildNumber: 1),
      );

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appUpdateServiceProvider.overrideWithValue(service)],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                theme: AppTheme.dark(),
                home: const Scaffold(
                  body: Column(
                    children: [
                      UpdateAvailableBanner(),
                      Expanded(child: Center(child: Text('Conteúdo'))),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );

      await container
          .read(appUpdateControllerProvider.notifier)
          .checkForUpdates(silent: false);
      await tester.pumpAndSettle();

      expect(find.text('Nova versão v0.2.0 disponível!'), findsOneWidget);

      await tester.tap(find.text('Atualizar'));
      await tester.pumpAndSettle();
      expect(find.byType(UpdateDialog), findsOneWidget);
      expect(find.text('SHA-256 verificado'), findsOneWidget);
      expect(find.text('Baixar e instalar'), findsOneWidget);

      await tester.tap(find.text('Depois'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Lembrar depois'));
      await tester.pumpAndSettle();
      expect(find.text('Nova versão v0.2.0 disponível!'), findsNothing);
    },
  );
}

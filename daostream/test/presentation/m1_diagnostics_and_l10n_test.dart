import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/crypto/catalog_envelope_crypto.dart';
import 'package:daostream/core/observability/app_logger.dart';
import 'package:daostream/core/observability/relay_telemetry.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/data/services/offline_chapter_storage.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/offline_download_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/app_shell.dart';
import 'package:daostream/presentation/screens/diagnostics_screen.dart';
import 'package:daostream/presentation/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryCachePersistence implements ICachePersistence {
  String? _raw;

  @override
  Future<void> deleteSnapshot() async => _raw = null;

  @override
  Future<String?> readSnapshot() async => _raw;

  @override
  Future<int> snapshotSizeBytes() async => _raw?.length ?? 0;

  @override
  Future<void> writeSnapshot(String jsonPayload) async => _raw = jsonPayload;
}

class _FakeOfflineStorage implements IOfflineChapterStorage {
  @override
  bool get isSupported => false;

  @override
  Future<bool> allFilesExist(List<String> paths) async => false;

  @override
  Future<void> clearAll() async {}

  @override
  Future<void> deleteChapterFolder(String chapterKey) async {}

  @override
  Future<Map<String, DownloadedChapterRecord>> loadIndex() async => const {};

  @override
  Future<void> saveIndex(Map<String, DownloadedChapterRecord> records) async {}

  @override
  Future<String> writePageBytes({
    required String chapterKey,
    required int pageIndex,
    required List<int> bytes,
  }) async => '';
}

void main() {
  test('AppPreferencesStore persists localeCode round-trip (en, pt, null)', () async {
    final store = AppPreferencesStore(persistence: _InMemoryCachePersistence());

    const initial = AppPreferencesData();
    expect(initial.localeCode, isNull);

    await store.save(initial.copyWith(localeCode: 'en'));
    final loadedEn = await store.load();
    expect(loadedEn.localeCode, 'en');

    await store.save(loadedEn.copyWith(localeCode: 'pt'));
    final loadedPt = await store.load();
    expect(loadedPt.localeCode, 'pt');

    await store.save(loadedPt.copyWith(clearLocaleCode: true));
    final loadedSystem = await store.load();
    expect(loadedSystem.localeCode, isNull);
  });

  testWidgets(
    'DiagnosticsScreen renders telemetry, Blossom servers, logs and copies report',
    (tester) async {
      final logger = AppLogger()
        ..info('RelayPool', 'Connected to relay.daostream.app')
        ..warning('MangaDex', 'HTTP 429 rate-limit backoff applied')
        ..error('SQLite', 'Disk checkpoint warning', error: 'SQLITE_BUSY');

      final telemetry = RelayTelemetry()
        ..registerRelays(const ['wss://relay.daostream.app'])
        ..recordRelayConnected('wss://relay.daostream.app')
        ..recordEventAccepted();

      final store = SqliteFtsLocalEventStore.inMemory(logger: logger);
      final keyRing = CatalogKeyRing(
        initialKeys: {'2026-12': Uint8List.fromList(List<int>.filled(32, 9))},
        activeKeyId: '2026-12',
      );
      addTearDown(() {
        telemetry.dispose();
        store.dispose();
      });

      String? copiedClipboard;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedClipboard = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(
              AppConfig.fromValues(
                envName: 'dev',
                relaysCsv: 'wss://relay.daostream.app',
                blossomCsv: 'https://blossom.daostream.app',
                gatewayApiUrl: 'https://daostream-gateway.dao-do-stream.workers.dev',
              ),
            ),
            catalogKeyRingProvider.overrideWithValue(keyRing),
            appLoggerProvider.overrideWithValue(logger),
            relayTelemetryProvider.overrideWithValue(telemetry),
            persistentLocalEventStoreProvider.overrideWithValue(store),
            localEventStoreProvider.overrideWithValue(store),
            offlineChapterStorageProvider.overrideWithValue(
              _FakeOfflineStorage(),
            ),
          ],
          child: const MaterialApp(
            locale: Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: DiagnosticsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Diagnóstico do App'), findsOneWidget);
      expect(find.text('Resumo do Sistema'), findsOneWidget);
      expect(find.text('Gateway & Catálogo Cifrado'), findsOneWidget);
      expect(find.text('2026-12'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('wss://relay.daostream.app'), 300);
      expect(find.text('wss://relay.daostream.app'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('https://blossom.daostream.app'),
        300,
      );
      expect(find.text('https://blossom.daostream.app'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('HTTP 429 rate-limit backoff applied'),
        300,
      );
      expect(find.text('HTTP 429 rate-limit backoff applied'), findsOneWidget);
      expect(find.text('Disk checkpoint warning'), findsOneWidget);

      // Filtra apenas erros
      final errorsChip = find.widgetWithText(ChoiceChip, 'Erros');
      await tester.ensureVisible(errorsChip);
      await tester.pumpAndSettle();
      await tester.tap(errorsChip);
      await tester.pumpAndSettle();
      expect(find.text('Disk checkpoint warning'), findsOneWidget);
      expect(find.text('Connected to relay.daostream.app'), findsNothing);

      // Copia relatório pelo botão da AppBar
      await tester.tap(find.byTooltip('Copiar relatório de diagnóstico'));
      await tester.pumpAndSettle();
      expect(copiedClipboard, isNotNull);
      expect(copiedClipboard, contains('# DaoStream Diagnostic Report'));
      expect(copiedClipboard, contains('## Gateway & Catalog Crypto'));
      expect(copiedClipboard, contains('active=2026-12'));
      expect(copiedClipboard, contains('wss://relay.daostream.app'));
      expect(copiedClipboard, contains('https://blossom.daostream.app'));
      expect(copiedClipboard, contains('## Reading Sources'));
      expect(copiedClipboard, contains('Disk checkpoint warning'));
    },
  );

  testWidgets('AppLocalizations switches DiagnosticsScreen & SettingsScreen to EN', (
    tester,
  ) async {
    final store = SqliteFtsLocalEventStore.inMemory();
    final prefsPersistence = _InMemoryCachePersistence();
    addTearDown(store.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          persistentLocalEventStoreProvider.overrideWithValue(store),
          localEventStoreProvider.overrideWithValue(store),
          appPreferencesPersistenceProvider.overrideWithValue(prefsPersistence),
          offlineChapterStorageProvider.overrideWithValue(_FakeOfflineStorage()),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Theme & Appearance'), findsOneWidget);
    expect(find.text('App Language'), findsOneWidget);
    expect(find.text('System'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    // Seleciona idioma inglês e verifica persistência no controller
    await tester.ensureVisible(find.text('English'));
    await tester.tap(find.text('English'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsScreen)),
    );
    expect(container.read(appPreferencesProvider).localeCode, 'en');

    await tester.scrollUntilVisible(find.text('Diagnostics'), 300);
    expect(find.text('Diagnostics'), findsOneWidget);
  });

  testWidgets('AppShell navigation renders English labels under Locale(en)', (
    tester,
  ) async {
    final store = SqliteFtsLocalEventStore.inMemory();
    addTearDown(store.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          persistentLocalEventStoreProvider.overrideWithValue(store),
          localEventStoreProvider.overrideWithValue(store),
          offlineChapterStorageProvider.overrideWithValue(_FakeOfflineStorage()),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppShell(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Explore'), findsWidgets);
    expect(find.text('Create'), findsWidgets);
    expect(find.text('Library'), findsWidgets);
    expect(find.text('Profile'), findsWidgets);
  });
}

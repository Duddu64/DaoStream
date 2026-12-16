import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/data/services/chapter_page_resolver.dart';
import 'package:daostream/data/services/offline_chapter_storage.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/offline_download_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/diagnostics_screen.dart';
import 'package:daostream/presentation/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _InMemoryPersistence implements ICachePersistence {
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

class _CustomPlugSource implements IChapterSource {
  @override
  ChapterSourceMetadata get metadata => const ChapterSourceMetadata(
    id: 'custom_cdn',
    displayName: 'Custom CDN',
    description: 'Custom pluggable source for test verification',
    isThirdParty: true,
  );

  @override
  bool get isRemote => true;

  @override
  bool canHandle({required WorkEntity work, required ChapterEntity chapter}) =>
      chapter.externalUrl?.contains('custom.example') == true;

  @override
  Future<ResolvedChapterPages> resolvePages({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) async {
    return const ResolvedChapterPages(
      pages: [MediaAsset(url: 'https://custom.example/page-1.webp')],
      sourceLabel: 'Custom CDN',
    );
  }
}

WorkEntity _sampleWork({String? mdWorkUuid}) {
  return WorkEntity(
    id: 'work-m2',
    coordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      identifier: 'work-m2',
    ),
    creatorPubKey:
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    title: 'M2 Pluggable Source Work',
    workType: WorkType.manhwa,
    readingDirection: ReadingDirection.vertical,
    status: WorkStatus.ongoing,
    externalIds: [
      if (mdWorkUuid != null)
        ExternalId(provider: 'mangadex', value: mdWorkUuid),
    ],
    updatedAt: DateTime.utc(2026, 1, 1),
  );
}

ChapterEntity _sampleChapter({
  List<MediaAsset> pages = const [],
  String? externalUrl,
  String? mdChapterUuid,
}) {
  return ChapterEntity(
    id: 'chap-m2',
    coordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      identifier: 'work-m2:c1:pt-BR',
    ),
    workCoordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      identifier: 'work-m2',
    ),
    publisherPubKey:
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    chapterNumber: 1,
    chapterNumberRaw: '1',
    title: 'Capítulo 1',
    language: 'pt-BR',
    sourceType: pages.isNotEmpty
        ? ChapterSourceType.creatorOriginal
        : ChapterSourceType.officialLink,
    pages: pages,
    externalUrl: externalUrl,
    externalIds: [
      if (mdChapterUuid != null)
        ExternalId(provider: 'mangadex', value: mdChapterUuid),
    ],
    publishedAt: DateTime.utc(2026, 1, 1),
  );
}

void main() {
  const sampleUuid = '11111111-2222-3333-4444-555555555555';

  test(
    'Build without third-party sources resolves NOSTR/Blossom imeta and never calls MangaDex HTTP',
    () async {
      var httpCalls = 0;
      final client = MockClient((req) async {
        httpCalls++;
        return http.Response('unexpected', 500);
      });

      final registry = ChapterSourceRegistry(
        sources: [
          const NostrBlossomChapterSource(),
          MangaDexChapterSource(
            resolver: MangaDexChapterPageResolver(client: client),
          ),
        ],
        allowThirdPartySources: false,
      );
      final resolver = RegistryChapterPageResolver(registry: registry);

      // 1. Nostr/Blossom nativo continua funcionando normalmente
      final nativeChapter = _sampleChapter(
        pages: const [
          MediaAsset(url: 'https://blossom.daostream.app/page1.webp'),
        ],
      );
      final nativeRes = await resolver.resolve(
        work: _sampleWork(),
        chapter: nativeChapter,
      );
      expect(nativeRes.hasPages, isTrue);
      expect(nativeRes.sourceLabel, 'NOSTR / Blossom');

      // 2. Capítulo MangaDex não dispara nenhuma chamada HTTP e vira link externo
      final mdChapter = _sampleChapter(
        mdChapterUuid: sampleUuid,
        externalUrl: 'https://mangadex.org/chapter/$sampleUuid',
      );
      expect(
        resolver.canResolveRemotely(work: _sampleWork(), chapter: mdChapter),
        isFalse,
      );
      final mdRes = await resolver.resolve(
        work: _sampleWork(),
        chapter: mdChapter,
      );
      expect(mdRes.hasPages, isFalse);
      expect(mdRes.isExternalOnly, isTrue);
      expect(mdRes.externalUrl, 'https://mangadex.org/chapter/$sampleUuid');
      expect(httpCalls, 0);
    },
  );

  test(
    'ChapterSourceRegistry supports custom pluggable IChapterSource and respects disabledSourceIds',
    () async {
      final work = _sampleWork();
      final chapter = _sampleChapter(
        externalUrl: 'https://custom.example/ch/1',
      );

      final enabledRegistry = ChapterSourceRegistry(
        sources: [const NostrBlossomChapterSource(), _CustomPlugSource()],
      );
      expect(
        enabledRegistry.canResolveRemotely(work: work, chapter: chapter),
        isTrue,
      );
      final res = await enabledRegistry.resolve(work: work, chapter: chapter);
      expect(res.hasPages, isTrue);
      expect(res.sourceLabel, 'Custom CDN');

      final disabledRegistry = ChapterSourceRegistry(
        sources: [const NostrBlossomChapterSource(), _CustomPlugSource()],
        disabledSourceIds: const {'custom_cdn'},
      );
      expect(
        disabledRegistry.canResolveRemotely(work: work, chapter: chapter),
        isFalse,
      );
      final fallback = await disabledRegistry.resolve(
        work: work,
        chapter: chapter,
      );
      expect(fallback.hasPages, isFalse);
      expect(fallback.isExternalOnly, isTrue);
    },
  );

  test('AppPreferencesStore persists disabledSourceIds round-trip', () async {
    final store = AppPreferencesStore(persistence: _InMemoryPersistence());
    const initial = AppPreferencesData();
    expect(initial.disabledSourceIds, isEmpty);

    await store.save(initial.copyWith(disabledSourceIds: const {'mangadex'}));
    final loaded = await store.load();
    expect(loaded.disabledSourceIds, contains('mangadex'));

    await store.save(loaded.copyWith(disabledSourceIds: const <String>{}));
    final cleared = await store.load();
    expect(cleared.disabledSourceIds, isEmpty);
  });

  testWidgets(
    'SettingsScreen toggles pluggable MangaDex source and DiagnosticsScreen reflects it',
    (tester) async {
      final store = SqliteFtsLocalEventStore.inMemory();
      final prefsPersistence = _InMemoryPersistence();
      addTearDown(store.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            persistentLocalEventStoreProvider.overrideWithValue(store),
            localEventStoreProvider.overrideWithValue(store),
            appPreferencesPersistenceProvider.overrideWithValue(
              prefsPersistence,
            ),
            offlineChapterStorageProvider.overrideWithValue(
              _FakeOfflineStorage(),
            ),
          ],
          child: const MaterialApp(
            locale: Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.scrollUntilVisible(
        find.text('Fontes de Leitura (Plugáveis)'),
        300,
      );
      expect(find.text('Fontes de Leitura (Plugáveis)'), findsOneWidget);
      expect(find.text('NOSTR / Blossom'), findsOneWidget);
      expect(find.text('MangaDex'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(
        container.read(chapterSourceRegistryProvider).isSourceActive('mangadex'),
        isTrue,
      );

      // Desativa MangaDex pelo SwitchListTile
      await tester.scrollUntilVisible(find.text('MangaDex'), 200);
      await tester.ensureVisible(find.text('MangaDex'));
      await tester.pump();
      await tester.tap(find.text('MangaDex'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        container.read(chapterSourceRegistryProvider).isSourceActive('mangadex'),
        isFalse,
      );
      expect(
        container
            .read(chapterSourceRegistryProvider)
            .isSourceActive('nostr_blossom'),
        isTrue,
      );
    },
  );

  testWidgets(
    'DiagnosticsScreen shows build-off status when ENABLE_THIRD_PARTY_SOURCES=false',
    (tester) async {
      final store = SqliteFtsLocalEventStore.inMemory();
      addTearDown(store.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(
              AppConfig.fromValues(
                envName: 'prod',
                enableThirdPartySources: false,
              ),
            ),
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

      await tester.scrollUntilVisible(
        find.textContaining('Fontes de Leitura (1/2)'),
        300,
      );
      expect(find.textContaining('Fontes de Leitura (1/2)'), findsOneWidget);
      expect(find.text('build-off'), findsOneWidget);
    },
  );
}

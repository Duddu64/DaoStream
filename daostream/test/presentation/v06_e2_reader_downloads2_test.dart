import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/services/offline_chapter_storage.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/offline_download_controller.dart';
import 'package:daostream/presentation/controllers/page_bookmarks_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/downloads_screen.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemCache implements ICachePersistence {
  String? raw;

  @override
  Future<void> deleteSnapshot() async => raw = null;

  @override
  Future<String?> readSnapshot() async => raw;

  @override
  Future<int> snapshotSizeBytes() async => raw?.length ?? 0;

  @override
  Future<void> writeSnapshot(String content) async => raw = content;
}

class _FakeSupportedOfflineStorage implements IOfflineChapterStorage {
  @override
  bool get isSupported => true;

  @override
  Future<bool> allFilesExist(List<String> paths) async => true;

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
  }) async => '/tmp/$pageIndex.jpg';
}

void main() {
  const pubkey =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const workCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: pubkey,
    identifier: 'heavenly-dao',
  );
  final work = WorkEntity(
    id: 'w1',
    coordinate: workCoord,
    creatorPubKey: pubkey,
    title: 'Heavenly Dao',
    readingDirection: ReadingDirection.ltr,
    updatedAt: DateTime.utc(2026, 12, 31),
  );
  final chapter = ChapterEntity(
    id: 'c1',
    coordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: pubkey,
      identifier: 'heavenly-dao:c1:pt-BR',
    ),
    workCoordinate: workCoord,
    publisherPubKey: pubkey,
    chapterNumberRaw: '1',
    chapterNumber: 1,
    title: 'Despertar',
    pages: const [
      MediaAsset(url: 'https://blossom.primal.net/p1.jpg'),
      MediaAsset(url: 'https://blossom.primal.net/p2.jpg'),
    ],
    publishedAt: DateTime.utc(2026, 12, 31),
  );

  group('Preferences & PageBookmarksController', () {
    test('AppPreferencesData round-trips download automation and ReaderScaleMode', () {
      const data = AppPreferencesData(
        autoDownloadNewChapters: true,
        autoDownloadWifiOnly: false,
        autoDeleteReadDownloads: true,
        readerExtra: ReaderExtraPreferences(
          scaleMode: ReaderScaleMode.fitHeight,
        ),
      );
      final decoded = AppPreferencesData.fromJson(data.toJson());
      expect(decoded.autoDownloadNewChapters, isTrue);
      expect(decoded.autoDownloadWifiOnly, isFalse);
      expect(decoded.autoDeleteReadDownloads, isTrue);
      expect(decoded.readerExtra.scaleMode, ReaderScaleMode.fitHeight);
    });

    test('PageBookmarksController toggles bookmarks and persists snapshot', () async {
      final cache = _MemCache();
      final container = ProviderContainer(
        overrides: [pageBookmarksPersistenceProvider.overrideWithValue(cache)],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(pageBookmarksProvider.notifier);
      final added = await ctrl.toggleBookmark(
        work: work,
        chapter: chapter,
        pageIndex: 1,
        imageUrl: 'https://blossom.primal.net/p2.jpg',
      );
      expect(added, isTrue);
      expect(
        container
            .read(pageBookmarksProvider)
            .isBookmarked(chapter.coordinate.toTagValue(), 1),
        isTrue,
      );
      expect(
        container
            .read(pageBookmarksProvider)
            .forWork(work.coordinate.toTagValue()),
        hasLength(1),
      );
      expect(cache.raw, isNotNull);

      final removed = await ctrl.toggleBookmark(
        work: work,
        chapter: chapter,
        pageIndex: 1,
      );
      expect(removed, isFalse);
      expect(container.read(pageBookmarksProvider).items, isEmpty);
    });
  });

  group('Reader 2.0 & Downloads Automation UI', () {
    testWidgets(
      'ReaderScreen bookmarks current page via top bar and switches ReaderScaleMode in settings',
      (tester) async {
        final bmCache = _MemCache();
        final prefsCache = _MemCache();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pageBookmarksPersistenceProvider.overrideWithValue(bmCache),
              appPreferencesPersistenceProvider.overrideWithValue(prefsCache),
            ],
            child: MaterialApp(
              locale: const Locale('pt'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: ReaderScreen(
                work: work,
                chapter: chapter,
                allChapters: [chapter],
              ),
            ),
          ),
        );
        await tester.pump();

        // Favoritar página atual pelo ícone na ReaderTopBar
        await tester.tap(find.byTooltip('Favoritar página atual'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Remover marcador desta página'), findsOneWidget);

        // Abrir configurações e selecionar "Ajustar à altura"
        await tester.tap(find.byTooltip('Configurações do leitor'));
        await tester.pumpAndSettle();
        final fitHeightChip = find.text('Ajustar à altura');
        await tester.ensureVisible(fitHeightChip);
        await tester.tap(fitHeightChip);
        await tester.pumpAndSettle();
        expect(find.text('Escala da página'), findsOneWidget);
      },
    );

    testWidgets(
      'DownloadsScreen shows Automação de Downloads card and persists toggles',
      (tester) async {
        final prefsCache = _MemCache();
        final container = ProviderContainer(
          overrides: [
            appPreferencesPersistenceProvider.overrideWithValue(prefsCache),
            offlineChapterStorageProvider.overrideWithValue(
              _FakeSupportedOfflineStorage(),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              locale: Locale('pt'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: DownloadsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Automação de Downloads'), findsOneWidget);
        await tester.tap(find.text('Automação de Downloads'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Baixar novos capítulos automaticamente'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apagar capítulo baixado após ler'));
        await tester.pumpAndSettle();

        final prefs = container.read(appPreferencesProvider);
        expect(prefs.autoDownloadNewChapters, isTrue);
        expect(prefs.autoDeleteReadDownloads, isTrue);
      },
    );
  });
}

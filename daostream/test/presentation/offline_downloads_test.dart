import 'dart:io';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/services/chapter_page_resolver.dart';
import 'package:daostream/data/services/offline_chapter_storage_io.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/offline_download_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/downloads_screen.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _pk = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

// PNG 1x1 transparente válido para renderização limpa em testes de widget.
const _tinyPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

final _sampleWork = WorkEntity(
  id: 'solo-offline',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: _pk,
    identifier: 'solo-offline',
  ),
  creatorPubKey: _pk,
  title: 'Solo Offline',
  workType: WorkType.manhwa,
  readingDirection: ReadingDirection.vertical,
  status: WorkStatus.ongoing,
  updatedAt: DateTime.utc(2026, 12, 11),
);

final _sampleChapter = ChapterEntity(
  id: 'solo-offline:v1:c1:pt-BR',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamChapter,
    pubkey: _pk,
    identifier: 'solo-offline:v1:c1:pt-BR',
  ),
  workCoordinate: _sampleWork.coordinate,
  publisherPubKey: _pk,
  chapterNumberRaw: '1',
  chapterNumber: 1,
  title: 'O Despertar',
  language: 'pt-BR',
  pages: const [
    MediaAsset(url: 'https://cdn.example.org/p1.png'),
    MediaAsset(url: 'https://cdn.example.org/p2.png'),
  ],
  publishedAt: DateTime.utc(2026, 12, 11),
);

class _StaticResolver implements IChapterPageResolver {
  @override
  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) => false;

  @override
  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) async {
    return ResolvedChapterPages(
      pages: chapter.pages,
      sourceLabel: 'NOSTR / Blossom',
    );
  }
}

class _OfflineFailingResolver implements IChapterPageResolver {
  @override
  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) => true;

  @override
  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) {
    throw StateError('Sem internet: não deveria chamar resolvedor remoto!');
  }
}

class _StubLibraryRepo implements ILibraryRepository {
  @override
  Stream<ReadingListEntity> listenToReadingLists(String ownerPubKey) =>
      const Stream<ReadingListEntity>.empty();
  @override
  Future<ReadingListEntity> saveReadingList({
    required ReadingListEntity list,
    required NostrSigner signer,
  }) async => list;
  @override
  Stream<ReadingProgressEntity> listenToReadingProgress(NostrSigner signer) =>
      const Stream<ReadingProgressEntity>.empty();
  @override
  Future<void> saveReadingProgress({
    required ReadingProgressEntity progress,
    required NostrSigner signer,
  }) async {}
  @override
  Stream<MuteListEntity> listenToMuteList(String ownerPubKey) =>
      const Stream<MuteListEntity>.empty();
  @override
  Future<void> saveMuteList({
    required MuteListEntity muteList,
    required NostrSigner signer,
  }) async {}
  @override
  Stream<RelayListEntity> listenToRelayList(String ownerPubKey) =>
      const Stream<RelayListEntity>.empty();
  @override
  Future<void> saveRelayList({
    required List<RelayEntity> relays,
    required NostrSigner signer,
  }) async {}
  @override
  Stream<FollowListEntity> listenToFollowList(String ownerPubKey) =>
      const Stream<FollowListEntity>.empty();
  @override
  Future<void> saveFollowList({
    required FollowListEntity followList,
    required NostrSigner signer,
  }) async {}
  @override
  Future<void> publishDeletion({
    required NostrSigner signer,
    List<String> eventIds = const [],
    List<AddressableCoordinate> coordinates = const [],
    List<int> kinds = const [],
    String reason = '',
  }) async {}
  @override
  Future<void> publishReport({
    required NostrSigner signer,
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
    String details = '',
  }) async {}
}

class _SignedOutAuth extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

void main() {
  test(
    'OfflineDownloadController downloads pages to disk, persists index across restarts, and deletes cleanly',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('daostream_off_');
      addTearDown(() async {
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } catch (_) {}
      });

      final mockClient = MockClient(
        (_) async => http.Response.bytes(_tinyPngBytes, 200),
      );
      final storage1 = DiskOfflineChapterStorage(
        overrideBaseDirPath: tempDir.path,
      );

      final c1 = ProviderContainer(
        overrides: [
          appPreferencesPersistenceProvider.overrideWithValue(
            MemoryCachePersistence(),
          ),
          offlineChapterStorageProvider.overrideWithValue(storage1),
          offlineDownloadHttpClientProvider.overrideWithValue(mockClient),
          chapterPageResolverProvider.overrideWithValue(_StaticResolver()),
        ],
      );
      addTearDown(c1.dispose);

      await c1.read(offlineDownloadControllerProvider.notifier).hydrate();
      await c1
          .read(offlineDownloadControllerProvider.notifier)
          .enqueueChapter(work: _sampleWork, chapter: _sampleChapter);

      // Aguarda drenagem da fila assíncrona.
      for (var i = 0; i < 40; i++) {
        if (c1
            .read(offlineDownloadControllerProvider)
            .isDownloaded(_sampleChapter.coordinate.toTagValue())) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final key = _sampleChapter.coordinate.toTagValue();
      final state1 = c1.read(offlineDownloadControllerProvider);
      expect(state1.isDownloaded(key), isTrue);
      expect(state1.recordFor(key)!.pageCount, 2);
      expect(state1.totalDownloadedBytes, _tinyPngBytes.length * 2);

      // Novo container simulando reinício do app em modo avião.
      final storage2 = DiskOfflineChapterStorage(
        overrideBaseDirPath: tempDir.path,
      );
      final c2 = ProviderContainer(
        overrides: [
          appPreferencesPersistenceProvider.overrideWithValue(
            MemoryCachePersistence(),
          ),
          offlineChapterStorageProvider.overrideWithValue(storage2),
          chapterPageResolverProvider.overrideWithValue(
            _OfflineFailingResolver(),
          ),
        ],
      );
      addTearDown(c2.dispose);

      await c2.read(offlineDownloadControllerProvider.notifier).hydrate();
      final restored = c2.read(offlineDownloadControllerProvider);
      expect(restored.isDownloaded(key), isTrue);
      final assets = c2
          .read(offlineDownloadControllerProvider.notifier)
          .offlineMediaAssetsFor(key);
      expect(assets, isNotNull);
      expect(assets!.length, 2);
      expect(assets.first.isLocalFile, isTrue);

      await c2
          .read(offlineDownloadControllerProvider.notifier)
          .deleteDownloadedChapter(key);
      expect(c2.read(offlineDownloadControllerProvider).isDownloaded(key), isFalse);
    },
  );

  testWidgets(
    'DownloadsScreen lists offline chapters and opens ReaderScreen without network calls',
    (tester) async {
      late Directory tempDir;
      late DiskOfflineChapterStorage storage;
      final key = _sampleChapter.coordinate.toTagValue();

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('daostream_ui_');
        storage = DiskOfflineChapterStorage(overrideBaseDirPath: tempDir.path);
        final p1 = await storage.writePageBytes(
          chapterKey: key,
          pageIndex: 1,
          bytes: _tinyPngBytes,
        );
        final p2 = await storage.writePageBytes(
          chapterKey: key,
          pageIndex: 2,
          bytes: _tinyPngBytes,
        );
        await storage.saveIndex({
          key: DownloadedChapterRecord(
            chapterKey: key,
            workKey: _sampleWork.coordinate.toTagValue(),
            workTitle: _sampleWork.title,
            workCoverUrl: '',
            readingDirectionName: 'vertical',
            chapterId: _sampleChapter.id,
            chapterNumberRaw: _sampleChapter.chapterNumberRaw,
            chapterNumber: _sampleChapter.chapterNumber,
            chapterTitle: _sampleChapter.title,
            language: _sampleChapter.language,
            pageFilePaths: [p1, p2],
            totalBytes: _tinyPngBytes.length * 2,
            downloadedAt: DateTime.utc(2026, 12, 11),
          ),
        });
      });

      addTearDown(() async {
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } catch (_) {}
      });

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cachePersistenceProvider.overrideWithValue(MemoryCachePersistence()),
            libraryPersistenceProvider.overrideWithValue(
              MemoryCachePersistence(),
            ),
            appPreferencesPersistenceProvider.overrideWithValue(
              MemoryCachePersistence(),
            ),
            libraryRepositoryProvider.overrideWithValue(_StubLibraryRepo()),
            authControllerProvider.overrideWith(_SignedOutAuth.new),
            offlineChapterStorageProvider.overrideWithValue(storage),
            chapterPageResolverProvider.overrideWithValue(
              _OfflineFailingResolver(),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                theme: AppTheme.dark(),
                home: const DownloadsScreen(),
              );
            },
          ),
        ),
      );
      await tester.runAsync(
        () => container.read(offlineDownloadControllerProvider.notifier).hydrate(),
      );
      await tester.pumpAndSettle();

      expect(find.text('Downloads Offline'), findsOneWidget);
      expect(find.text('1 capítulo(s) salvo(s)'), findsOneWidget);
      expect(find.text('Solo Offline'), findsOneWidget);
      expect(find.text('Cap. 1 — O Despertar'), findsOneWidget);

      // Abre diretamente no ReaderScreen offline (sem chamar _OfflineFailingResolver!).
      await tester.tap(find.text('Cap. 1 — O Despertar'));
      await tester.pumpAndSettle();

      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);
    },
  );
}

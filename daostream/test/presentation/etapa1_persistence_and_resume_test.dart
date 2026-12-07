import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/theme_controller.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/screens/work_detail_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SignedOutAuth extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

class _SignedInAuth extends AuthController {
  final NostrSigner _signer;
  final String _pubKey;

  _SignedInAuth(this._signer, this._pubKey);

  @override
  Future<AuthSessionState> build() async => AuthSessionState(
    signer: _signer,
    pubKeyHex: _pubKey,
    npub: Nip19Helper.tryEncodeNpub(_pubKey),
    source: SignerSource.localVault,
  );
}

class _SpyLibraryRepository implements ILibraryRepository {
  final List<ReadingListEntity> remoteLists;
  final List<ReadingProgressEntity> remoteProgress;
  final List<ReadingListEntity> savedLists = <ReadingListEntity>[];
  final List<ReadingProgressEntity> savedProgress = <ReadingProgressEntity>[];

  _SpyLibraryRepository({
    this.remoteLists = const [],
    this.remoteProgress = const [],
  });

  @override
  Stream<ReadingListEntity> listenToReadingLists(String ownerPubKey) =>
      Stream.fromIterable(remoteLists);

  @override
  Future<ReadingListEntity> saveReadingList({
    required ReadingListEntity list,
    required NostrSigner signer,
  }) async {
    savedLists.add(list);
    return list;
  }

  @override
  Stream<ReadingProgressEntity> listenToReadingProgress(NostrSigner signer) =>
      Stream.fromIterable(remoteProgress);

  @override
  Future<void> saveReadingProgress({
    required ReadingProgressEntity progress,
    required NostrSigner signer,
  }) async {
    savedProgress.add(progress);
  }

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

class _SingleWorkRepo implements IWorkRepository {
  final ChapterEntity chapter;
  _SingleWorkRepo(this.chapter);

  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) => const Stream<WorkEntity>.empty();

  @override
  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) => const [];

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => Stream.fromIterable([chapter]);

  @override
  Stream<ReviewEntity> listenToReviews(AddressableCoordinate workCoordinate) =>
      const Stream<ReviewEntity>.empty();

  @override
  ({double average, int count}) getRatingSummary(
    AddressableCoordinate workCoordinate,
  ) => (average: 0, count: 0);

  @override
  Stream<ChapterCommentEntity> listenToComments(
    AddressableCoordinate rootAddress,
  ) => const Stream<ChapterCommentEntity>.empty();

  @override
  Future<WorkEntity> publishWork({
    required WorkEntity work,
    required NostrSigner signer,
  }) async => work;

  @override
  Future<ChapterEntity> publishChapter({
    required ChapterEntity chapter,
    required NostrSigner signer,
  }) async => chapter;

  @override
  Future<ReviewEntity> publishReview({
    required ReviewEntity review,
    required NostrSigner signer,
  }) async => review;

  @override
  Future<ChapterCommentEntity> publishComment({
    required AddressableCoordinate rootAddress,
    required String content,
    required NostrSigner signer,
    String? parentEventId,
    String? parentAuthorPubKey,
    String? spoilerWarning,
  }) async => throw UnimplementedError();
}

void main() {
  const pubkey =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  final sampleWork = WorkEntity(
    id: 'omniscient-reader',
    coordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: pubkey,
      identifier: 'omniscient-reader',
    ),
    creatorPubKey: pubkey,
    title: 'Omniscient Reader',
    workType: WorkType.manhwa,
    readingDirection: ReadingDirection.vertical,
    status: WorkStatus.ongoing,
    updatedAt: DateTime.utc(2026, 12, 6),
  );

  final sampleChapter = ChapterEntity(
    id: 'omniscient-reader:c1:pt-BR',
    coordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: pubkey,
      identifier: 'omniscient-reader:c1:pt-BR',
    ),
    workCoordinate: sampleWork.coordinate,
    publisherPubKey: pubkey,
    chapterNumberRaw: '1',
    chapterNumber: 1,
    title: 'Prólogo',
    sourceType: ChapterSourceType.officialLink,
    externalUrl: 'https://webtoons.com/ep1',
    publishedAt: DateTime.utc(2026, 12, 6),
  );

  group('AppPreferencesController persistence', () {
    test('persists theme, NSFW filter, and reader settings across container restarts', () async {
      final sharedPersistence = MemoryCachePersistence();

      final container1 = ProviderContainer(
        overrides: [
          appPreferencesPersistenceProvider.overrideWithValue(sharedPersistence),
        ],
      );
      await container1.read(appPreferencesProvider.notifier).hydrate();
      await container1
          .read(appPreferencesProvider.notifier)
          .setThemeMode(AppThemeMode.amoled);
      await container1
          .read(appPreferencesProvider.notifier)
          .setIncludeNsfw(true);
      await container1
          .read(appPreferencesProvider.notifier)
          .setReaderAmoledBackground(false);
      await container1
          .read(appPreferencesProvider.notifier)
          .setReaderNightDimOpacity(0.35);
      await container1
          .read(appPreferencesProvider.notifier)
          .setPreferredReaderMode('rtl');
      container1.dispose();

      // Simula reabertura do app
      final container2 = ProviderContainer(
        overrides: [
          appPreferencesPersistenceProvider.overrideWithValue(sharedPersistence),
        ],
      );
      addTearDown(container2.dispose);
      await container2.read(appPreferencesProvider.notifier).hydrate();

      expect(container2.read(appThemeModeProvider), AppThemeMode.amoled);
      final restored = container2.read(appPreferencesProvider);
      expect(restored.includeNsfw, isTrue);
      expect(restored.readerAmoledBackground, isFalse);
      expect(restored.readerNightDimOpacity, closeTo(0.35, 0.001));
      expect(restored.preferredReaderMode, 'rtl');
    });
  });

  group('LibraryController persistence & NIP-51/NIP-78 hydration', () {
    test('persists library categories and reading progress across restarts', () async {
      final sharedLibraryPersistence = MemoryCachePersistence();

      final container1 = ProviderContainer(
        overrides: [
          libraryPersistenceProvider.overrideWithValue(sharedLibraryPersistence),
          authControllerProvider.overrideWith(_SignedOutAuth.new),
          libraryRepositoryProvider.overrideWithValue(_SpyLibraryRepository()),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
        ],
      );

      await container1
          .read(libraryControllerProvider.notifier)
          .setWorkStatusCategory(sampleWork, ReadingListCategory.reading);
      await container1
          .read(libraryControllerProvider.notifier)
          .setWorkStatusCategory(sampleWork, ReadingListCategory.favorites);
      container1
          .read(libraryControllerProvider.notifier)
          .updateReadingProgress(
            work: sampleWork,
            chapter: sampleChapter,
            currentPage: 14,
            scrollRatio: 0.72,
            markChapterRead: true,
          );
      await Future<void>.delayed(Duration.zero);
      container1.dispose();

      // Novo container simulando reinício do app
      final container2 = ProviderContainer(
        overrides: [
          libraryPersistenceProvider.overrideWithValue(sharedLibraryPersistence),
          authControllerProvider.overrideWith(_SignedOutAuth.new),
          libraryRepositoryProvider.overrideWithValue(_SpyLibraryRepository()),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
        ],
      );
      addTearDown(container2.dispose);

      await container2
          .read(libraryControllerProvider.notifier)
          .hydrateFromLocal();

      final restored = container2.read(libraryControllerProvider);
      expect(restored.categoryOf(sampleWork.coordinate), ReadingListCategory.reading);
      expect(restored.isFavorite(sampleWork.coordinate), isTrue);

      final progress = restored.progressFor(sampleWork.coordinate);
      expect(progress, isNotNull);
      expect(progress!.currentPage, 14);
      expect(progress.scrollRatio, closeTo(0.72, 0.001));
      expect(progress.readChapters, contains('1'));
    });

    test('hydrates remote NIP-51 lists and NIP-78 progress on login and syncs moved categories', () async {
      final user = NostrKeyPairs.generate();
      final signer = LocalNostrSigner(user);
      final userPk = user.public.toLowerCase();

      final remoteList = ReadingListEntity(
        id: '1' * 64,
        coordinate: AddressableCoordinate(
          kind: NostrKinds.bookmarkSet,
          pubkey: userPk,
          identifier: ReadingListCategory.reading.reservedDTag,
        ),
        ownerPubKey: userPk,
        dTag: ReadingListCategory.reading.reservedDTag,
        category: ReadingListCategory.reading,
        title: 'Lendo agora',
        workCoordinates: [sampleWork.coordinate],
        updatedAt: DateTime.utc(2026, 12, 6, 10, 0),
      );
      final remoteProgress = ReadingProgressEntity(
        workCoordinate: sampleWork.coordinate,
        lastChapterCoordinate: sampleChapter.coordinate,
        lastChapterNumber: '1',
        currentPage: 7,
        scrollRatio: 0.55,
        readChapters: const {'1'},
        updatedAt: DateTime.utc(2026, 12, 6, 11, 0),
      );

      final spyRepo = _SpyLibraryRepository(
        remoteLists: [remoteList],
        remoteProgress: [remoteProgress],
      );

      final container = ProviderContainer(
        overrides: [
          libraryPersistenceProvider.overrideWithValue(MemoryCachePersistence()),
          authControllerProvider.overrideWith(() => _SignedInAuth(signer, userPk)),
          libraryRepositoryProvider.overrideWithValue(spyRepo),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
          libraryProgressSyncDebounceProvider.overrideWithValue(
            const Duration(milliseconds: 10),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Dispara auth + library build
      await container.read(authControllerProvider.future);
      container.read(libraryControllerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final hydrated = container.read(libraryControllerProvider);
      expect(hydrated.categoryOf(sampleWork.coordinate), ReadingListCategory.reading);
      expect(hydrated.progressFor(sampleWork.coordinate)?.currentPage, 7);

      // Mover de Lendo agora -> Concluídos deve sincronizar AMBAS as listas no relay
      await container
          .read(libraryControllerProvider.notifier)
          .setWorkStatusCategory(sampleWork, ReadingListCategory.completed);

      final syncedCats = spyRepo.savedLists.map((l) => l.category).toSet();
      expect(
        syncedCats,
        containsAll([ReadingListCategory.reading, ReadingListCategory.completed]),
      );
    });
  });

  testWidgets('WorkDetailScreen displays Continue Reading CTA and resumes ReaderScreen at saved page', (
    tester,
  ) async {
    final libraryPersistence = MemoryCachePersistence();
    final container = ProviderContainer(
      overrides: [
        libraryPersistenceProvider.overrideWithValue(libraryPersistence),
        appPreferencesPersistenceProvider.overrideWithValue(
          MemoryCachePersistence(),
        ),
        authControllerProvider.overrideWith(_SignedOutAuth.new),
        libraryRepositoryProvider.overrideWithValue(_SpyLibraryRepository()),
        workRepositoryProvider.overrideWithValue(_SingleWorkRepo(sampleChapter)),
        localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
      ],
    );
    addTearDown(container.dispose);

    container.read(libraryControllerProvider.notifier).updateReadingProgress(
      work: sampleWork,
      chapter: sampleChapter,
      currentPage: 4,
      scrollRatio: 0.5,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: WorkDetailScreen(work: sampleWork),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Continuar Cap. 1 (Pág. 5)'), findsOneWidget);

    await tester.tap(find.text('Continuar Cap. 1 (Pág. 5)'));
    await tester.pumpAndSettle();

    final reader = tester.widget<ReaderScreen>(find.byType(ReaderScreen));
    expect(reader.initialPage, 4);
    expect(reader.initialScrollRatio, closeTo(0.5, 0.001));
  });
}

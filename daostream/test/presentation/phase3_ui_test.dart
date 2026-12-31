import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/genre_taxonomy.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/repositories/profile_repository.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/catalog_controller.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/app_shell.dart';
import 'package:daostream/presentation/screens/catalog_screen.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/screens/work_detail_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _pkA = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final _sampleWork1 = WorkEntity(
  id: 'solo-leveling',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: _pkA,
    identifier: 'solo-leveling',
  ),
  creatorPubKey: _pkA,
  title: 'Solo Leveling',
  workType: WorkType.manhwa,
  readingDirection: ReadingDirection.vertical,
  status: WorkStatus.completed,
  summary: 'Caçadores entram em dungeons.',
  genres: [GenreTaxonomy.toCanonicalGenre('action')!],
  updatedAt: DateTime.utc(2026, 12, 1),
);

final _sampleWork2 = WorkEntity(
  id: 'vagabond',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: _pkA,
    identifier: 'vagabond',
  ),
  creatorPubKey: _pkA,
  title: 'Vagabond',
  workType: WorkType.manga,
  readingDirection: ReadingDirection.rtl,
  status: WorkStatus.hiatus,
  summary: 'Jornada de Miyamoto Musashi.',
  genres: [GenreTaxonomy.toCanonicalGenre('seinen')!],
  updatedAt: DateTime.utc(2026, 11, 20),
);

final _sampleChapter = ChapterEntity(
  id: 'solo-leveling:c1:pt-BR',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamChapter,
    pubkey: _pkA,
    identifier: 'solo-leveling:c1:pt-BR',
  ),
  workCoordinate: _sampleWork1.coordinate,
  publisherPubKey: _pkA,
  chapterNumberRaw: '1',
  chapterNumber: 1,
  title: 'O Caçador Mais Fraco',
  sourceType: ChapterSourceType.officialLink,
  externalUrl: 'https://tapas.io/series/solo-leveling-comic/ep1',
  publishedAt: DateTime.utc(2026, 12, 1),
);

final _sampleReview = ReviewEntity(
  id: '1' * 64,
  coordinate: AddressableCoordinate(
    kind: NostrKinds.daoStreamReview,
    pubkey: _pkA,
    identifier: 'review:${_sampleWork1.coordinate.toTagValue()}',
  ),
  workCoordinate: _sampleWork1.coordinate,
  authorPubKey: _pkA,
  rating: 9.0,
  verdict: ReviewVerdict.recommended,
  content: 'Luta final incrível contra os Monarcas!',
  spoilerWarning: 'Spoiler do arco final',
  createdAt: DateTime.utc(2026, 12, 1),
);

class _FakeFeedRepo implements IFeedRepository {
  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

  @override
  Stream<PostEntity> listenToFollowingFeed({
    required List<String> authors,
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

  @override
  Stream<PostEntity> listenToThreadReplies(
    String rootEventId, {
    int limit = 100,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
    List<MediaAsset> media = const [],
    List<String> mentionedPubKeys = const [],
    String? quotedEventId,
    String? quotedAuthorPubKey,
    List<String> pollOptions = const [],
    DateTime? pollEndsAt,
  }) async {}

  @override
  Future<PostEntity> publishReply({
    required PostEntity parentPost,
    required String content,
    required NostrSigner signer,
    String? spoilerWarning,
  }) async => parentPost;
}

class _FakeWorkRepo implements IWorkRepository {
  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) => Stream.fromIterable([_sampleWork1, _sampleWork2]);

  @override
  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) => [_sampleWork1, _sampleWork2];

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => Stream.fromIterable([_sampleChapter]);

  @override
  Stream<ReviewEntity> listenToReviews(AddressableCoordinate workCoordinate) =>
      Stream.fromIterable([_sampleReview]);

  @override
  ({double average, int count}) getRatingSummary(
    AddressableCoordinate workCoordinate,
  ) => (average: 9.0, count: 1);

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
  }) async => ChapterCommentEntity(
    id: '2' * 64,
    authorPubKey: _pkA,
    rootAddress: rootAddress,
    rootKind: rootAddress.kind,
    content: content,
    spoilerWarning: spoilerWarning,
    createdAt: DateTime.utc(2026, 12, 1),
  );
}

class _FakeProfileRepo implements IProfileRepository {
  @override
  UserProfileEntity? getCachedProfile(String pubkey) => null;

  @override
  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys) =>
      const Stream<UserProfileEntity>.empty();

  @override
  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile) async =>
      profile;
}

class _FakeLibraryRepo implements ILibraryRepository {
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

class _SignedOutAuthController extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

Widget _wrapWithScope(Widget child) {
  return ProviderScope(
    overrides: [
      cachePersistenceProvider.overrideWithValue(MemoryCachePersistence()),
      libraryPersistenceProvider.overrideWithValue(MemoryCachePersistence()),
      appPreferencesPersistenceProvider.overrideWithValue(
        MemoryCachePersistence(),
      ),
      feedRepositoryProvider.overrideWithValue(_FakeFeedRepo()),
      workRepositoryProvider.overrideWithValue(_FakeWorkRepo()),
      profileRepositoryProvider.overrideWithValue(_FakeProfileRepo()),
      libraryRepositoryProvider.overrideWithValue(_FakeLibraryRepo()),
      authControllerProvider.overrideWith(_SignedOutAuthController.new),
      feedInitialTimeoutProvider.overrideWithValue(
        const Duration(milliseconds: 10),
      ),
      catalogInitialTimeoutProvider.overrideWithValue(
        const Duration(milliseconds: 10),
      ),
    ],
    child: MaterialApp(theme: AppTheme.dark(), home: child),
  );
}

void main() {
  testWidgets('AppShell navigates across Feed, Explorar, Biblioteca, and Perfil', (
    tester,
  ) async {
    await tester.pumpWidget(_wrapWithScope(const AppShell()));
    await tester.pumpAndSettle();

    expect(find.text('DaoStream'), findsOneWidget);

    await tester.tap(find.text('Explorar'));
    await tester.pumpAndSettle();
    expect(find.text('Explorar Catálogo'), findsOneWidget);
    expect(find.text('Solo Leveling'), findsOneWidget);

    await tester.tap(find.text('Biblioteca'));
    await tester.pumpAndSettle();
    expect(find.text('Minha Biblioteca'), findsOneWidget);

    await tester.tap(find.text('Perfil'));
    await tester.pumpAndSettle();
    expect(find.text('Conecte sua identidade NOSTR'), findsOneWidget);
    expect(find.byTooltip('Configurações'), findsOneWidget);

    await tester.tap(find.byTooltip('Configurações'));
    await tester.pumpAndSettle();
    expect(find.text('Configurações'), findsOneWidget);
    expect(find.text('AMOLED (Leitura noturna)'), findsOneWidget);
  });

  testWidgets('CatalogScreen filters works by search query and WorkType', (
    tester,
  ) async {
    await tester.pumpWidget(_wrapWithScope(const CatalogScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('Vagabond'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Vagabond');
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(SliverGrid),
        matching: find.text('Vagabond'),
      ),
      findsOneWidget,
    );
    expect(find.text('Solo Leveling'), findsNothing);
  });

  testWidgets('WorkDetailScreen reveals NIP-36 spoiler review and opens ReaderScreen', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapWithScope(WorkDetailScreen(work: _sampleWork1)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cap. 1 — O Caçador Mais Fraco'), findsOneWidget);

    // Muda para aba Reviews e verifica SpoilerShield
    await tester.tap(find.text('Reviews'));
    await tester.pumpAndSettle();
    expect(find.text('Spoiler do arco final'), findsOneWidget);
    expect(find.text('Luta final incrível contra os Monarcas!'), findsNothing);

    await tester.tap(find.text('Mostrar conteúdo'));
    await tester.pumpAndSettle();
    expect(find.text('Luta final incrível contra os Monarcas!'), findsOneWidget);

    // Volta para Capítulos e abre ReaderScreen
    await tester.tap(find.text('Capítulos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cap. 1 — O Caçador Mais Fraco'));
    await tester.pumpAndSettle();

    expect(find.byType(ReaderScreen), findsOneWidget);
    expect(find.text('Capítulo disponível em fonte oficial'), findsOneWidget);

    // Abre configurações do leitor e alterna modo para Horizontal RTL
    await tester.tap(find.byTooltip('Configurações do leitor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Horizontal (Mangá RTL)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Horizontal (Mangá RTL)'), findsWidgets);
  });
}

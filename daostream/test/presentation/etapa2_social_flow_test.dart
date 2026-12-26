import 'dart:async';
import 'dart:convert';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/datasources/nostr_data_source.dart';
import 'package:daostream/data/mappers/interaction_mapper.dart';
import 'package:daostream/data/mappers/work_mapper.dart';
import 'package:daostream/data/repositories/feed.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/tag.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/repositories/interaction_repository.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/repositories/profile_repository.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/follow_controller.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/post_thread_screen.dart';
import 'package:daostream/presentation/screens/user_profile_screen.dart';
import 'package:daostream/presentation/screens/work_detail_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/widgets/post_card.dart';
import 'package:daostream/presentation/widgets/post_composer_sheet.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SignedInAuth extends AuthController {
  final NostrSigner signer;
  final String pubKeyHex;

  _SignedInAuth(this.signer, this.pubKeyHex);

  @override
  Future<AuthSessionState> build() async =>
      AuthSessionState(signer: signer, pubKeyHex: pubKeyHex);
}

class _CapturingDataSource implements INostrDataSource {
  final List<NostrEvent> publishedEvents = [];

  @override
  Future<void> initRelays({List<String>? relaysUrl}) async {}

  @override
  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters) =>
      const Stream<NostrEvent>.empty();

  @override
  Stream<NostrEvent> subscribeManhuaContent({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
  }) => const Stream<NostrEvent>.empty();

  @override
  Future<NostrEvent> publishEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    required NostrSigner signer,
    DateTime? createdAt,
  }) async {
    final event = await signer.signEvent(
      kind: kind,
      content: content,
      tags: tags,
      createdAt: createdAt,
    );
    publishedEvents.add(event);
    return event;
  }

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {
    publishedEvents.add(event);
  }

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
}

class _FakeInteractionRepo implements IInteractionRepository {
  final List<InteractionEntity> interactions;

  _FakeInteractionRepo(this.interactions);

  @override
  Stream<InteractionEntity> watchInteractions({
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
  }) => Stream<InteractionEntity>.fromIterable(interactions);

  @override
  Future<InteractionEntity> publishReaction({
    String? targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int? targetKind,
    String reactionContent = '+',
    required NostrSigner signer,
  }) async => InteractionEntity(
    eventId: '1' * 64,
    targetEventId: targetEventId,
    senderPubKey: await signer.getPublicKey(),
    type: InteractionType.like,
    createdAt: DateTime.now().toUtc(),
  );

  @override
  Future<InteractionEntity> publishRepost({
    required String targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int targetKind = 1,
    required NostrSigner signer,
  }) async => InteractionEntity(
    eventId: '2' * 64,
    targetEventId: targetEventId,
    senderPubKey: await signer.getPublicKey(),
    type: InteractionType.repost,
    createdAt: DateTime.now().toUtc(),
  );
}

class _SpyLibraryRepo implements ILibraryRepository {
  final List<FollowListEntity> initialFollowLists;
  final List<FollowListEntity> savedFollowLists = [];
  final List<List<String>> deletedEventIdBatches = [];

  _SpyLibraryRepo({this.initialFollowLists = const []});

  @override
  Stream<FollowListEntity> listenToFollowList(String ownerPubKey) =>
      Stream<FollowListEntity>.fromIterable(initialFollowLists);

  @override
  Future<void> saveFollowList({
    required FollowListEntity followList,
    required NostrSigner signer,
  }) async {
    savedFollowLists.add(followList);
  }

  @override
  Future<void> publishDeletion({
    required NostrSigner signer,
    List<String> eventIds = const [],
    List<AddressableCoordinate> coordinates = const [],
    List<int> kinds = const [],
    String reason = '',
  }) async {
    deletedEventIdBatches.add(eventIds);
  }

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
  Future<void> publishReport({
    required NostrSigner signer,
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
    String details = '',
  }) async {}
}

class _SpyFeedRepo implements IFeedRepository {
  final List<PostEntity> threadReplies;
  final List<({String content, AddressableCoordinate? work})> publishedPosts =
      [];
  final List<({PostEntity parent, String content})> publishedReplies = [];

  _SpyFeedRepo({this.threadReplies = const []});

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
  }) => Stream<PostEntity>.fromIterable(threadReplies);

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
  }) async {
    publishedPosts.add((content: content, work: referencedWork));
  }

  @override
  Future<PostEntity> publishReply({
    required PostEntity parentPost,
    required String content,
    required NostrSigner signer,
    String? spoilerWarning,
  }) async {
    publishedReplies.add((parent: parentPost, content: content));
    final author = await signer.getPublicKey();
    return PostEntity(
      id: '9' * 64,
      authorPubKey: author,
      content: content,
      createdAt: DateTime.now().toUtc(),
      rootEventId: parentPost.rootEventId ?? parentPost.id,
      replyToEventId: parentPost.rootEventId != null ? parentPost.id : null,
      tags: const [],
    );
  }
}

class _StubProfileRepo implements IProfileRepository {
  final Map<String, UserProfileEntity> profiles;

  _StubProfileRepo(this.profiles);

  @override
  UserProfileEntity? getCachedProfile(String pubkey) =>
      profiles[pubkey.toLowerCase()];

  @override
  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys) =>
      Stream<UserProfileEntity>.fromIterable(
        pubkeys.map((p) => profiles[p.toLowerCase()]).whereType<UserProfileEntity>(),
      );

  @override
  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile) async =>
      profile;
}

class _StubWorkRepo implements IWorkRepository {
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
  }) => const Stream<ChapterEntity>.empty();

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
  final nostr = Nostr.instance;
  final userKeys = nostr.services.keys.generateKeyPair();
  final authorKeys = nostr.services.keys.generateKeyPair();
  final lnurlKeys = nostr.services.keys.generateKeyPair();
  final userSigner = LocalNostrSigner(userKeys);
  final authorSigner = LocalNostrSigner(authorKeys);
  final lnurlSigner = LocalNostrSigner(lnurlKeys);

  final workCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: authorKeys.public.toLowerCase(),
    identifier: 'omniscient-reader',
  );

  final sampleWork = WorkEntity(
    id: 'omniscient-reader',
    coordinate: workCoord,
    creatorPubKey: authorKeys.public.toLowerCase(),
    title: 'Omniscient Reader',
    workType: WorkType.manhwa,
    summary: 'Um leitor solitário sobrevive ao apocalipse da sua novel favorita.',
    updatedAt: DateTime.utc(2026, 12, 6),
  );

  final samplePost = PostEntity(
    id: 'a' * 64,
    authorPubKey: authorKeys.public.toLowerCase(),
    content: 'Capítulo novo de Omniscient Reader foi insano!',
    createdAt: DateTime.utc(2026, 12, 6, 12),
    referencedWorkCoordinate: workCoord,
    tags: const [TagEntity(id: 'manhwa', name: 'manhwa')],
  );

  group('Etapa 2 — Domain & Controllers', () {
    test('InteractionMapper parses verified NIP-57 Zap Receipt (kind 9735)', () async {
      final zapReq = await userSigner.signEvent(
        kind: NostrKinds.zapRequest,
        content: 'Ótimo post!',
        tags: [
          ['amount', '210000'],
          ['p', authorKeys.public.toLowerCase()],
          ['e', samplePost.id],
        ],
      );
      final receipt = await lnurlSigner.signEvent(
        kind: NostrKinds.zapReceipt,
        content: '',
        tags: [
          ['p', authorKeys.public.toLowerCase()],
          ['e', samplePost.id],
          ['bolt11', 'lnbc2100n1test'],
          ['description', jsonEncode(zapReq.toMap())],
        ],
      );

      final parsed = InteractionMapper().tryFromNostrEvent(receipt);
      expect(parsed, isNotNull);
      expect(parsed!.type, InteractionType.zap);
      expect(parsed.zapAmountSats, 210);
      expect(parsed.senderPubKey, userKeys.public.toLowerCase());
      expect(parsed.targetEventId, samplePost.id);
    });

    test('FeedRepository.publishReply emits NIP-10 root & reply markers', () async {
      final ds = _CapturingDataSource();
      final repo = FeedRepository(ds);

      // 1. Reply direto no post raiz -> apenas marcador 'root'
      final firstReply = await repo.publishReply(
        parentPost: samplePost,
        content: 'Concordo totalmente!',
        signer: userSigner,
      );
      expect(ds.publishedEvents.length, 1);
      final firstTags = ds.publishedEvents.first.tags!;
      expect(
        firstTags.any(
          (t) => t.length >= 4 && t[0] == 'e' && t[1] == samplePost.id && t[3] == 'root',
        ),
        isTrue,
      );
      expect(
        firstTags.any((t) => t[0] == 'a' && t[1] == workCoord.toTagValue()),
        isTrue,
      );

      // 2. Reply aninhado -> 'root' + 'reply'
      await repo.publishReply(
        parentPost: firstReply,
        content: 'Qual foi sua cena favorita?',
        signer: authorSigner,
      );
      final secondTags = ds.publishedEvents.last.tags!;
      expect(
        secondTags.any(
          (t) => t.length >= 4 && t[0] == 'e' && t[1] == samplePost.id && t[3] == 'root',
        ),
        isTrue,
      );
      expect(
        secondTags.any(
          (t) => t.length >= 4 && t[0] == 'e' && t[1] == firstReply.id && t[3] == 'reply',
        ),
        isTrue,
      );
    });

    test('FollowController hydrates NIP-02 list and toggles follow/unfollow', () async {
      final spyLib = _SpyLibraryRepo(
        initialFollowLists: [
          FollowListEntity(
            ownerPubKey: userKeys.public.toLowerCase(),
            contacts: [FollowContact(pubKey: 'b' * 64)],
            updatedAt: DateTime.utc(2026, 12, 6),
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(
            () => _SignedInAuth(userSigner, userKeys.public.toLowerCase()),
          ),
          libraryRepositoryProvider.overrideWithValue(spyLib),
        ],
      );
      addTearDown(container.dispose);

      await container.read(authControllerProvider.future);
      container.read(followControllerProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(container.read(followControllerProvider).isFollowing('b' * 64), isTrue);

      final followed = await container
          .read(followControllerProvider.notifier)
          .toggleFollow(authorKeys.public.toLowerCase());
      expect(followed, isTrue);
      expect(
        container
            .read(followControllerProvider)
            .isFollowing(authorKeys.public.toLowerCase()),
        isTrue,
      );
      expect(spyLib.savedFollowLists.last.followedPubKeys, contains(authorKeys.public.toLowerCase()));

      final unfollowed = await container
          .read(followControllerProvider.notifier)
          .toggleFollow(authorKeys.public.toLowerCase());
      expect(unfollowed, isFalse);
      expect(
        container
            .read(followControllerProvider)
            .isFollowing(authorKeys.public.toLowerCase()),
        isFalse,
      );
    });
  });

  group('Etapa 2 — Social Widgets', () {
    testWidgets(
      'PostCard shows live counters, opens WorkDetailScreen via work chip, and opens UserProfileScreen with NIP-02 Follow',
      (tester) async {
        final spyLib = _SpyLibraryRepo();
        final localStore = IndexedLocalEventStore();
        final workEvent = await authorSigner.signEvent(
          kind: NostrKinds.daoStreamWork,
          content: sampleWork.summary,
          tags: WorkMapper().toTags(sampleWork),
        );
        localStore.upsertEvent(workEvent);

        final fakeInteractions = _FakeInteractionRepo([
          InteractionEntity(
            eventId: 'c' * 64,
            targetEventId: samplePost.id,
            senderPubKey: '1' * 64,
            type: InteractionType.like,
            createdAt: DateTime.utc(2026, 12, 6),
          ),
          InteractionEntity(
            eventId: 'd' * 64,
            targetEventId: samplePost.id,
            senderPubKey: '2' * 64,
            type: InteractionType.like,
            createdAt: DateTime.utc(2026, 12, 6),
          ),
          InteractionEntity(
            eventId: 'e' * 64,
            targetEventId: samplePost.id,
            senderPubKey: '3' * 64,
            type: InteractionType.repost,
            createdAt: DateTime.utc(2026, 12, 6),
          ),
          InteractionEntity(
            eventId: 'f' * 64,
            targetEventId: samplePost.id,
            senderPubKey: '4' * 64,
            type: InteractionType.zap,
            zapAmountSats: 500,
            createdAt: DateTime.utc(2026, 12, 6),
          ),
        ]);

        final profileRepo = _StubProfileRepo({
          authorKeys.public.toLowerCase(): UserProfileEntity(
            pubKey: authorKeys.public.toLowerCase(),
            name: 'kimdokja',
            displayName: 'Kim Dokja',
            about: 'Leitor de webnovels e manhwas',
            nip05: 'dokja@daostream.org',
            nip05Verified: true,
          ),
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(userSigner, userKeys.public.toLowerCase()),
              ),
              nostrDataSourceProvider.overrideWithValue(_CapturingDataSource()),
              localEventStoreProvider.overrideWithValue(localStore),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              appPreferencesPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              interactionRepositoryProvider.overrideWithValue(fakeInteractions),
              profileRepositoryProvider.overrideWithValue(profileRepo),
              libraryRepositoryProvider.overrideWithValue(spyLib),
              workRepositoryProvider.overrideWithValue(_StubWorkRepo()),
              feedRepositoryProvider.overrideWithValue(_SpyFeedRepo()),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(body: PostCard(post: samplePost)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Contadores reais visíveis
        expect(find.text('2'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('500 sats'), findsOneWidget);

        // Chip da obra exibe o título resolvido e abre WorkDetailScreen
        expect(find.text('Obra: Omniscient Reader'), findsOneWidget);
        await tester.tap(find.text('Obra: Omniscient Reader'));
        await tester.pumpAndSettle();
        expect(find.byType(WorkDetailScreen), findsOneWidget);

        // Volta e abre perfil público clicando no autor
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Kim Dokja'));
        await tester.pumpAndSettle();

        expect(find.byType(UserProfileScreen), findsOneWidget);
        expect(find.text('Seguir'), findsOneWidget);

        await tester.tap(find.text('Seguir'));
        await tester.pumpAndSettle();

        expect(find.text('Seguindo'), findsOneWidget);
        expect(
          spyLib.savedFollowLists.last.followedPubKeys,
          contains(authorKeys.public.toLowerCase()),
        );
      },
    );

    testWidgets(
      'PostCard allows author to delete own post via NIP-09 (kind 5)',
      (tester) async {
        final spyLib = _SpyLibraryRepo();
        final ownPost = PostEntity(
          id: 'b' * 64,
          authorPubKey: userKeys.public.toLowerCase(),
          content: 'Meu próprio post para testar exclusão NIP-09',
          createdAt: DateTime.utc(2026, 12, 6, 13),
          tags: const [],
        );

        final container = ProviderContainer(
          overrides: [
            authControllerProvider.overrideWith(
              () => _SignedInAuth(userSigner, userKeys.public.toLowerCase()),
            ),
            nostrDataSourceProvider.overrideWithValue(_CapturingDataSource()),
            localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
            interactionRepositoryProvider.overrideWithValue(
              _FakeInteractionRepo(const []),
            ),
            profileRepositoryProvider.overrideWithValue(_StubProfileRepo({})),
            libraryRepositoryProvider.overrideWithValue(spyLib),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(body: PostCard(post: ownPost)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Excluir post (NIP-09)'), findsOneWidget);
        await tester.tap(find.byTooltip('Excluir post (NIP-09)'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Excluir'));
        await tester.pumpAndSettle();

        expect(
          spyLib.deletedEventIdBatches.expand((ids) => ids),
          contains(ownPost.id),
        );
        expect(container.read(deletedEventIdsProvider), contains(ownPost.id));
      },
    );

    testWidgets(
      'PostThreadScreen loads NIP-10 replies and publishes a new reply',
      (tester) async {
        final existingReply = PostEntity(
          id: '7' * 64,
          authorPubKey: authorKeys.public.toLowerCase(),
          content: 'Primeira resposta na thread!',
          createdAt: DateTime.utc(2026, 12, 6, 12, 5),
          rootEventId: samplePost.id,
          tags: const [],
        );
        final spyFeed = _SpyFeedRepo(threadReplies: [existingReply]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(userSigner, userKeys.public.toLowerCase()),
              ),
              nostrDataSourceProvider.overrideWithValue(_CapturingDataSource()),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              interactionRepositoryProvider.overrideWithValue(
                _FakeInteractionRepo(const []),
              ),
              profileRepositoryProvider.overrideWithValue(_StubProfileRepo({})),
              feedRepositoryProvider.overrideWithValue(spyFeed),
              libraryRepositoryProvider.overrideWithValue(_SpyLibraryRepo()),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: PostThreadScreen(rootPost: samplePost),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Primeira resposta na thread!'), findsOneWidget);

        await tester.enterText(
          find.byType(TextField).last,
          'Também adorei esse capítulo!',
        );
        await tester.tap(find.byTooltip('Enviar resposta NIP-10'));
        await tester.pumpAndSettle();

        expect(spyFeed.publishedReplies.length, 1);
        expect(
          spyFeed.publishedReplies.first.content,
          'Também adorei esse capítulo!',
        );
        expect(find.text('Também adorei esse capítulo!'), findsOneWidget);
      },
    );

    testWidgets(
      'PostComposerSheet lets user attach a work and publishes referencedWork coordinate',
      (tester) async {
        final spyFeed = _SpyFeedRepo();
        final localStore = IndexedLocalEventStore();
        final workEvent = await authorSigner.signEvent(
          kind: NostrKinds.daoStreamWork,
          content: sampleWork.summary,
          tags: WorkMapper().toTags(sampleWork),
        );
        localStore.upsertEvent(workEvent);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(userSigner, userKeys.public.toLowerCase()),
              ),
              localEventStoreProvider.overrideWithValue(localStore),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              feedRepositoryProvider.overrideWithValue(spyFeed),
              libraryRepositoryProvider.overrideWithValue(_SpyLibraryRepo()),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(body: PostComposerSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Vincular obra (opcional)'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Omniscient Reader'));
        await tester.pumpAndSettle();

        expect(find.text('Obra: Omniscient Reader'), findsOneWidget);

        await tester.enterText(
          find.byType(TextField).first,
          'Recomendo muito essa obra!',
        );
        await tester.tap(find.text('Publicar'));
        await tester.pumpAndSettle();

        expect(spyFeed.publishedPosts.length, 1);
        expect(spyFeed.publishedPosts.first.work, workCoord);
      },
    );
  });
}

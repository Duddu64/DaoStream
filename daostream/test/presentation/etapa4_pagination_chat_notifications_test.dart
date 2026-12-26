import 'dart:async';
import 'dart:convert';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/datasources/nostr_data_source.dart';
import 'package:daostream/data/repositories/work_repository.dart';
import 'package:daostream/data/services/nip17_dm_service.dart';
import 'package:daostream/domain/entities/app_notification.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/direct_message.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/repositories/profile_repository.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/catalog_controller.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/notifications_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/messages_screen.dart';
import 'package:daostream/presentation/screens/notifications_screen.dart';
import 'package:daostream/presentation/screens/user_profile_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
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

class _PaginatedFeedRepo implements IFeedRepository {
  final List<PostEntity> initialPosts;
  final List<PostEntity> olderPosts;
  final List<DateTime?> recordedUntils = [];

  _PaginatedFeedRepo({
    required this.initialPosts,
    required this.olderPosts,
  });

  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) {
    recordedUntils.add(until);
    if (until == null) {
      return Stream<PostEntity>.fromIterable(initialPosts);
    }
    final matching = olderPosts
        .where((p) => !p.createdAt.isAfter(until))
        .toList(growable: false);
    return Stream<PostEntity>.fromIterable(matching);
  }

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

class _PaginatedWorkRepo implements IWorkRepository {
  final List<WorkEntity> initialWorks;
  final List<WorkEntity> olderWorks;
  final List<WorkEntity> remoteSearchResults;
  final List<DateTime?> recordedUntils = [];
  final List<String?> recordedSearches = [];

  _PaginatedWorkRepo({
    required this.initialWorks,
    required this.olderWorks,
    required this.remoteSearchResults,
  });

  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) {
    recordedUntils.add(until);
    recordedSearches.add(search);
    if (search != null && search.isNotEmpty) {
      return Stream<WorkEntity>.fromIterable(remoteSearchResults);
    }
    if (until != null) {
      return Stream<WorkEntity>.fromIterable(olderWorks);
    }
    return Stream<WorkEntity>.fromIterable(initialWorks);
  }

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

class _FilterCapturingDataSource implements INostrDataSource {
  final List<List<NostrFilter>> capturedFilters = [];
  final List<NostrEvent> eventsToEmit;

  _FilterCapturingDataSource({this.eventsToEmit = const []});

  @override
  Future<void> initRelays({List<String>? relaysUrl}) async {}

  @override
  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters) {
    capturedFilters.add(filters);
    return Stream<NostrEvent>.fromIterable(eventsToEmit);
  }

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
  }) => signer.signEvent(kind: kind, content: content, tags: tags);

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {}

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

class _FakeNip17DmService extends Nip17DmService {
  final List<DirectMessageEntity> incoming;
  final List<({String recipient, String content})> sentLog = [];

  _FakeNip17DmService(this.incoming)
    : super(nostrDataSource: _FilterCapturingDataSource());

  @override
  Stream<DirectMessageEntity> listenIncomingMessages(NostrSigner mySigner) =>
      Stream<DirectMessageEntity>.fromIterable(incoming);

  @override
  Future<DirectMessageEntity> sendDirectMessage({
    required String recipientPubKey,
    required String content,
    required NostrSigner senderSigner,
    String? subject,
    bool sendSelfCopy = true,
  }) async {
    sentLog.add((recipient: recipientPubKey, content: content));
    final sender = await senderSigner.getPublicKey();
    return DirectMessageEntity(
      id: 'sent-${sentLog.length}',
      senderPubKey: sender.toLowerCase(),
      recipientPubKey: recipientPubKey.toLowerCase(),
      content: content,
      subject: subject,
      createdAt: DateTime.now().toUtc(),
    );
  }
}

void main() {
  final nostr = Nostr.instance;
  final meKeys = nostr.services.keys.generateKeyPair();
  final aliceKeys = nostr.services.keys.generateKeyPair();
  final bobKeys = nostr.services.keys.generateKeyPair();
  final lnurlKeys = nostr.services.keys.generateKeyPair();

  final meSigner = LocalNostrSigner(meKeys);
  final aliceSigner = LocalNostrSigner(aliceKeys);
  final bobSigner = LocalNostrSigner(bobKeys);
  final lnurlSigner = LocalNostrSigner(lnurlKeys);

  final mePk = meKeys.public.toLowerCase();
  final alicePk = aliceKeys.public.toLowerCase();
  final bobPk = bobKeys.public.toLowerCase();

  group('Etapa 4 — Infinite Scroll & NIP-50 Search', () {
    test('ManhuaFeedNotifier.loadMore paginates via until cursor', () async {
      final postNew = PostEntity(
        id: '1' * 64,
        authorPubKey: alicePk,
        content: 'Post mais recente',
        createdAt: DateTime.utc(2026, 12, 6, 12, 0),
        tags: const [],
      );
      final postOld = PostEntity(
        id: '2' * 64,
        authorPubKey: bobPk,
        content: 'Post anterior',
        createdAt: DateTime.utc(2026, 12, 6, 10, 0),
        tags: const [],
      );

      final repo = _PaginatedFeedRepo(
        initialPosts: [postNew],
        olderPosts: [postOld],
      );

      final container = ProviderContainer(
        overrides: [
          feedRepositoryProvider.overrideWithValue(repo),
          feedInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 30),
          ),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(manhuaFeedProvider.future);
      expect(initial.map((p) => p.id), [postNew.id]);

      final added = await container
          .read(manhuaFeedProvider.notifier)
          .loadMore(timeout: const Duration(milliseconds: 30));
      expect(added, 1);
      expect(
        repo.recordedUntils.last,
        postNew.createdAt.subtract(const Duration(seconds: 1)),
      );

      final after = container.read(manhuaFeedProvider).value!;
      expect(after.map((p) => p.id), [postNew.id, postOld.id]);

      // Segunda página vazia -> hasMore vira false
      final added2 = await container
          .read(manhuaFeedProvider.notifier)
          .loadMore(timeout: const Duration(milliseconds: 30));
      expect(added2, 0);
      expect(container.read(manhuaFeedProvider.notifier).hasMore, isFalse);
    });

    test('CatalogWorksNotifier paginates with until and runs NIP-50 remote search', () async {
      WorkEntity makeWork(String slug, String title, DateTime ts) => WorkEntity(
        id: slug,
        coordinate: AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: alicePk,
          identifier: slug,
        ),
        creatorPubKey: alicePk,
        title: title,
        updatedAt: ts,
      );

      final w1 = makeWork('w1', 'Solo Leveling', DateTime.utc(2026, 12, 6, 12));
      final w2 = makeWork('w2', 'Tower of God', DateTime.utc(2026, 12, 6, 9));
      final wSearch = makeWork('w3', 'Vagabond', DateTime.utc(2026, 12, 6, 11));

      final repo = _PaginatedWorkRepo(
        initialWorks: [w1],
        olderWorks: [w2],
        remoteSearchResults: [wSearch],
      );

      final container = ProviderContainer(
        overrides: [
          workRepositoryProvider.overrideWithValue(repo),
          catalogInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 30),
          ),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(catalogWorksProvider.future);
      expect(initial.map((w) => w.id), ['w1']);

      final loadedMore = await container
          .read(catalogWorksProvider.notifier)
          .loadMore(timeout: const Duration(milliseconds: 30));
      expect(loadedMore, 1);
      expect(repo.recordedUntils.last, isNotNull);

      final foundRemote = await container
          .read(catalogWorksProvider.notifier)
          .searchRemoteNip50(
            'vagabond',
            timeout: const Duration(milliseconds: 30),
          );
      expect(foundRemote, 1);
      expect(repo.recordedSearches.last, 'vagabond');
      expect(
        container.read(catalogWorksProvider).value!.map((w) => w.id),
        containsAll(['w1', 'w2', 'w3']),
      );
    });

    test('WorkRepository.listenToWorks forwards NIP-50 search and until to NostrFilter', () async {
      final ds = _FilterCapturingDataSource();
      final repo = WorkRepository(
        nostrDataSource: ds,
        localStore: IndexedLocalEventStore(),
      );

      final until = DateTime.utc(2026, 12, 5);
      await repo.listenToWorks(until: until, search: 'berserk').toList();

      expect(ds.capturedFilters.length, 1);
      final filter = ds.capturedFilters.first.single;
      expect(filter.until, until);
      expect(filter.additionalFilters?['search'], 'berserk');
    });
  });

  group('Etapa 4 — Grouped Messages & Notifications', () {
    testWidgets(
      'MessagesScreen groups DMs by contact and opens ConversationChatScreen to send encrypted replies',
      (tester) async {
        final fakeDm = _FakeNip17DmService([
          DirectMessageEntity(
            id: 'dm-bob-1',
            senderPubKey: bobPk,
            recipientPubKey: mePk,
            content: 'E aí, leu o capítulo novo?',
            createdAt: DateTime.utc(2026, 12, 6, 10, 0),
          ),
          DirectMessageEntity(
            id: 'dm-alice-1',
            senderPubKey: alicePk,
            recipientPubKey: mePk,
            content: 'Oi! Adorei sua review.',
            createdAt: DateTime.utc(2026, 12, 6, 11, 0),
          ),
          DirectMessageEntity(
            id: 'dm-alice-2',
            senderPubKey: mePk,
            recipientPubKey: alicePk,
            content: 'Valeu Alice!',
            createdAt: DateTime.utc(2026, 12, 6, 11, 5),
          ),
        ]);

        final profileRepo = _StubProfileRepo({
          alicePk: UserProfileEntity(
            pubKey: alicePk,
            name: 'alice',
            displayName: 'Alice Reader',
          ),
          bobPk: UserProfileEntity(
            pubKey: bobPk,
            name: 'bob',
            displayName: 'Bob Creator',
          ),
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(meSigner, mePk),
              ),
              nip17DmServiceProvider.overrideWithValue(fakeDm),
              profileRepositoryProvider.overrideWithValue(profileRepo),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              appPreferencesPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const MessagesScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Alice Reader'), findsOneWidget);
        expect(find.text('Bob Creator'), findsOneWidget);
        expect(find.text('Você: Valeu Alice!'), findsOneWidget);

        // Abre conversa com Alice
        await tester.tap(find.text('Alice Reader'));
        await tester.pumpAndSettle();

        expect(find.byType(ConversationChatScreen), findsOneWidget);
        expect(find.text('Oi! Adorei sua review.'), findsOneWidget);
        expect(find.text('Valeu Alice!'), findsOneWidget);

        // Envia nova mensagem cifrada na conversa
        await tester.enterText(
          find.byType(TextField),
          'Vamos ler o arco seguinte juntos!',
        );
        await tester.tap(find.byTooltip('Enviar DM cifrada (NIP-17)'));
        await tester.pumpAndSettle();

        expect(fakeDm.sentLog.length, 1);
        expect(fakeDm.sentLog.first.recipient, alicePk);
        expect(
          find.text('Vamos ler o arco seguinte juntos!'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'NotificationsScreen displays replies, mentions, reactions, verified NIP-57 zaps, and filters by category',
      (tester) async {
        final replyEvent = await aliceSigner.signEvent(
          kind: NostrKinds.shortTextNote,
          content: 'Excelente teoria sobre o final!',
          tags: [
            ['e', 'a' * 64, '', 'root'],
            ['p', mePk],
          ],
        );
        final reactionEvent = await bobSigner.signEvent(
          kind: NostrKinds.reaction,
          content: '+',
          tags: [
            ['e', 'a' * 64],
            ['p', mePk],
          ],
        );
        final zapReq = await aliceSigner.signEvent(
          kind: NostrKinds.zapRequest,
          content: 'Parabéns pela tradução!',
          tags: [
            ['amount', '420000'],
            ['p', mePk],
            ['e', 'a' * 64],
          ],
        );
        final zapReceipt = await lnurlSigner.signEvent(
          kind: NostrKinds.zapReceipt,
          content: '',
          tags: [
            ['p', mePk],
            ['e', 'a' * 64],
            ['bolt11', 'lnbc4200n1test'],
            ['description', jsonEncode(zapReq.toMap())],
          ],
        );
        final selfMention = await meSigner.signEvent(
          kind: NostrKinds.shortTextNote,
          content: 'Evento próprio ignorado',
          tags: [
            ['p', mePk],
          ],
        );

        // Valida parser puro diretamente
        expect(
          parseNotificationFromEvent(
            event: selfMention,
            currentUserPubKey: mePk,
          ),
          isNull,
        );
        final parsedZap = parseNotificationFromEvent(
          event: zapReceipt,
          currentUserPubKey: mePk,
        );
        expect(parsedZap?.type, NotificationType.zap);
        expect(parsedZap?.zapAmountSats, 420);

        final ds = _FilterCapturingDataSource(
          eventsToEmit: [replyEvent, reactionEvent, zapReceipt, selfMention],
        );
        final profileRepo = _StubProfileRepo({
          alicePk: UserProfileEntity(
            pubKey: alicePk,
            name: 'alice',
            displayName: 'Alice',
          ),
          bobPk: UserProfileEntity(
            pubKey: bobPk,
            name: 'bob',
            displayName: 'Bob',
          ),
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(meSigner, mePk),
              ),
              nostrDataSourceProvider.overrideWithValue(ds),
              profileRepositoryProvider.overrideWithValue(profileRepo),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              appPreferencesPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const NotificationsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Alice respondeu a você'), findsOneWidget);
        expect(find.text('Bob curtiu sua publicação'), findsOneWidget);
        expect(find.text('Alice enviou 420 sats de Zap'), findsOneWidget);
        expect(find.text('Evento próprio ignorado'), findsNothing);

        // Filtra apenas Zaps
        await tester.tap(find.text('Zaps'));
        await tester.pumpAndSettle();

        expect(find.text('Alice enviou 420 sats de Zap'), findsOneWidget);
        expect(find.text('Bob curtiu sua publicação'), findsNothing);

        // Tocar na notificação abre o perfil público do autor
        await tester.tap(find.text('Alice enviou 420 sats de Zap'));
        await tester.pumpAndSettle();
        expect(find.byType(UserProfileScreen), findsOneWidget);
      },
    );
  });
}

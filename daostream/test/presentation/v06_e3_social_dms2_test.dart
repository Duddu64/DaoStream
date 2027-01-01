import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/core/routing/daostream_deep_link.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/domain/entities/direct_message.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/tag.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/catalog_controller.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/screens/feed_screen.dart';
import 'package:daostream/presentation/screens/messages_screen.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuthController extends AuthController {
  final AuthSessionState _session;
  _FakeAuthController(this._session);

  @override
  Future<AuthSessionState> build() async => _session;
}

class _FakeSigner implements NostrSigner {
  final String _pubKeyHex;
  const _FakeSigner(this._pubKeyHex);

  @override
  Future<String> getPublicKey() async => _pubKeyHex;

  @override
  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<String> nip44Encrypt(String peerPubKey, String plaintext) {
    throw UnimplementedError();
  }

  @override
  Future<String> nip44Decrypt(String peerPubKey, String ciphertext) {
    throw UnimplementedError();
  }
}

class _StaticFeedNotifier extends ManhuaFeedNotifier {
  final List<PostEntity> _posts;
  _StaticFeedNotifier(this._posts);

  @override
  Future<List<PostEntity>> build() async => _posts;

  @override
  bool get hasMore => false;
}

class _StaticCatalogWorksNotifier extends CatalogWorksNotifier {
  @override
  Future<List<WorkEntity>> build() async => const <WorkEntity>[];
}

void main() {
  const myPk =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const peerPk =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const workCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: peerPk,
    identifier: 'reverend-insanity',
  );

  group('computeFeedTrendingScore', () {
    test('ranks high-engagement rich post above older plain post', () {
      final now = DateTime.utc(2026, 12, 31, 18, 0);
      final plainOld = PostEntity(
        id: 'p1',
        authorPubKey: peerPk,
        content: 'Post antigo simples',
        createdAt: now.subtract(const Duration(days: 5)),
        tags: const [],
      );
      final trendingRich = PostEntity(
        id: 'p2',
        authorPubKey: peerPk,
        content: 'Debate épico com enquete e imagem!',
        createdAt: now.subtract(const Duration(hours: 2)),
        tags: const [TagEntity(id: 'cultivation', name: 'cultivation')],
        media: const [MediaAsset(url: 'https://blossom.primal.net/a.jpg')],
        referencedWorkCoordinate: workCoord,
        poll: const PollSpec(
          options: [
            PollOption(id: 'a', label: 'Sim'),
            PollOption(id: 'b', label: 'Não'),
          ],
        ),
      );

      final oldScore = computeFeedTrendingScore(
        post: plainOld,
        summary: const InteractionSummary(),
        now: now,
      );
      final richScore = computeFeedTrendingScore(
        post: trendingRich,
        summary: const InteractionSummary(
          likesCount: 12,
          repostsCount: 4,
          zapsSatsTotal: 500,
        ),
        now: now,
      );

      expect(richScore, greaterThan(oldScore * 5));
    });
  });

  group('Unread Direct Messages badge logic', () {
    test(
      'counts only unread incoming peer DMs and clears on markConversationRead',
      () async {
        final t1 = DateTime.utc(2026, 12, 31, 10, 0);
        final t2 = DateTime.utc(2026, 12, 31, 11, 0);
        final dms = <DirectMessageEntity>[
          DirectMessageEntity(
            id: 'dm1',
            senderPubKey: peerPk,
            recipientPubKey: myPk,
            content: 'Oi!',
            createdAt: t1,
          ),
          DirectMessageEntity(
            id: 'dm2',
            senderPubKey: peerPk,
            recipientPubKey: myPk,
            content: 'Viu o capítulo novo?',
            createdAt: t2,
          ),
          DirectMessageEntity(
            id: 'dm3',
            senderPubKey: myPk,
            recipientPubKey: peerPk,
            content: 'Mensagem enviada por mim (não deve contar)',
            createdAt: t2,
          ),
        ];

        final container = ProviderContainer(
          overrides: [
            authControllerProvider.overrideWith(
              () => _FakeAuthController(
                const AuthSessionState(
                  signer: _FakeSigner(myPk),
                  pubKeyHex: myPk,
                  npub: 'npub1test',
                  source: SignerSource.localVault,
                ),
              ),
            ),
            incomingDirectMessagesProvider.overrideWith(
              (ref) => Stream.value(dms),
            ),
          ],
        );
        addTearDown(container.dispose);

        final subIncoming = container.listen(
          incomingDirectMessagesProvider,
          (_, _) {},
        );
        final subUnread = container.listen(
          unreadDirectMessagesCountProvider,
          (_, _) {},
        );
        addTearDown(() {
          subIncoming.close();
          subUnread.close();
        });

        await container.read(authControllerProvider.future);
        await container.read(incomingDirectMessagesProvider.future);

        expect(container.read(unreadDirectMessagesCountProvider), 2);

        // Marca lido até t1 -> resta 1 não lida (t2)
        container
            .read(dmReadTimestampsProvider.notifier)
            .markConversationRead(peerPk, at: t1);
        expect(container.read(unreadDirectMessagesCountProvider), 1);

        // Marca lido em t2 -> zera
        container
            .read(dmReadTimestampsProvider.notifier)
            .markConversationRead(peerPk, at: t2);
        expect(container.read(unreadDirectMessagesCountProvider), 0);
      },
    );
  });

  group('FeedScreen — Em Alta, Busca Instantânea & Badge DM', () {
    testWidgets(
      'toggles Em Alta, filters posts via search bar and shows DM badge',
      (tester) async {
        final now = DateTime.utc(2026, 12, 31, 18, 0);
        final posts = <PostEntity>[
          PostEntity(
            id: '1111111111111111111111111111111111111111111111111111111111111111',
            authorPubKey: peerPk,
            content: 'Capítulo incrível de Fang Yuan hoje!',
            createdAt: now.subtract(const Duration(hours: 1)),
            tags: const [TagEntity(id: 'xianxia', name: 'xianxia')],
          ),
          PostEntity(
            id: '2222222222222222222222222222222222222222222222222222222222222222',
            authorPubKey: peerPk,
            content: 'Recomendação de manhwa cyberpunk com ação frenética',
            createdAt: now.subtract(const Duration(hours: 3)),
            tags: const [TagEntity(id: 'cyberpunk', name: 'cyberpunk')],
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _FakeAuthController(const AuthSessionState.signedOut()),
              ),
              manhuaFeedProvider.overrideWith(() => _StaticFeedNotifier(posts)),
              catalogWorksProvider.overrideWith(_StaticCatalogWorksNotifier.new),
              unreadDirectMessagesCountProvider.overrideWithValue(3),
              profileByPubKeyProvider.overrideWith(
                (ref, pk) => Stream.value(
                  UserProfileEntity(
                    pubKey: pk,
                    name: 'Leitor Dao',
                    updatedAt: now,
                  ),
                ),
              ),
              postInteractionSummaryProvider.overrideWith(
                (ref, eventId) => Stream.value(const InteractionSummary()),
              ),
            ],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale('pt'),
              home: FeedScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verifica as 3 abas + badge de DM = 3
        expect(find.text('Global'), findsOneWidget);
        expect(find.text('Em Alta'), findsOneWidget);
        expect(find.text('Seguindo'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);

        // Troca para aba Em Alta sem erros
        await tester.tap(find.text('Em Alta'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Fang Yuan'), findsOneWidget);
        expect(find.textContaining('ação frenética'), findsOneWidget);

        // Abre busca instantânea e filtra por "#cyberpunk"
        await tester.tap(find.byTooltip('Buscar no feed'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('feed_search_field')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('feed_search_field')),
          '#cyberpunk',
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(find.textContaining('ação frenética'), findsOneWidget);
        expect(find.textContaining('Fang Yuan'), findsNothing);

        // Termo sem correspondência exibe estado vazio específico
        await tester.enterText(
          find.byKey(const Key('feed_search_field')),
          'inexistente_xyz',
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(find.text('Nenhum post corresponde à busca.'), findsOneWidget);
      },
    );
  });

  group('ConversationChatScreen — Bolhas Ricas & Anexos', () {
    testWidgets(
      'renders Blossom photo/recommend work buttons and clickable Work Card in DM bubble',
      (tester) async {
        final now = DateTime.utc(2026, 12, 31, 18, 0);
        final naddr = Nip19Codec.encodeNaddr(workCoord);
        final workUrl = DaoStreamDeepLink.buildWorkUri(workCoord);
        expect(naddr, isNotNull);
        expect(workUrl, contains(naddr!));

        final store = IndexedLocalEventStore();
        store.upsertEvent(
          NostrEvent(
            id: '3333333333333333333333333333333333333333333333333333333333333333',
            kind: NostrKinds.daoStreamWork,
            pubkey: peerPk,
            content: 'Uma jornada épica pelo Dao.',
            createdAt: now,
            sig: '0' * 128,
            tags: const [
              ['d', 'reverend-insanity'],
              ['title', 'Reverend Insanity'],
              ['schema', 'daostream.work.v1'],
              ['type', 'manhua'],
            ],
          ),
        );

        final dmWithWork = DirectMessageEntity(
          id: 'dm-work-1',
          senderPubKey: peerPk,
          recipientPubKey: myPk,
          content: 'Leia essa obra!\n$workUrl',
          createdAt: now,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localEventStoreProvider.overrideWithValue(store),
              authControllerProvider.overrideWith(
                () => _FakeAuthController(
                  const AuthSessionState(
                    signer: _FakeSigner(myPk),
                    pubKeyHex: myPk,
                    npub: 'npub1me',
                    source: SignerSource.localVault,
                  ),
                ),
              ),
              incomingDirectMessagesProvider.overrideWith(
                (ref) => Stream.value(<DirectMessageEntity>[dmWithWork]),
              ),
              profileByPubKeyProvider.overrideWith(
                (ref, pk) => Stream.value(
                  UserProfileEntity(
                    pubKey: pk,
                    name: 'Amigo Cultivo',
                    updatedAt: now,
                  ),
                ),
              ),
            ],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: Locale('pt'),
              home: ConversationChatScreen(peerPubKey: peerPk),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Botões de anexo no rodapé
        expect(find.byTooltip('Enviar foto (Blossom)'), findsOneWidget);
        expect(find.byTooltip('Recomendar obra'), findsOneWidget);

        // Bolha rica renderizando texto + Work Card com título resolvido do cache
        expect(find.text('Leia essa obra!'), findsOneWidget);
        expect(find.text('Reverend Insanity'), findsOneWidget);
        expect(find.text('Toque para abrir obra no DaoStream'), findsOneWidget);
      },
    );
  });
}

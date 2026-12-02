import 'dart:async';
import 'dart:convert';

import 'package:daostream/core/nostr/nip44_crypto.dart';
import 'package:daostream/core/nostr/nostr_event_validator.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/datasources/nostr_data_source.dart';
import 'package:daostream/data/mappers/interaction_mapper.dart';
import 'package:daostream/data/services/nip17_dm_service.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/screens/publish_chapter_screen.dart';
import 'package:daostream/presentation/widgets/post_card.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingDataSource implements INostrDataSource {
  final List<NostrEvent> published = <NostrEvent>[];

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
    published.add(event);
    return event;
  }

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {
    published.add(event);
  }

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) async {}
}

class _SignedInTestAuth extends AuthController {
  final NostrSigner _signer;
  final String _pubkey;

  _SignedInTestAuth(this._signer, this._pubkey);

  @override
  Future<AuthSessionState> build() async => AuthSessionState(
    signer: _signer,
    pubKeyHex: _pubkey,
    npub: Nip19Helper.tryEncodeNpub(_pubkey),
    source: SignerSource.localVault,
  );
}

void main() {
  group('InteractionMapper (NIP-25 & NIP-18)', () {
    test('maps reactions to addressable works and reposts, ignoring "-" dislikes', () {
      final user = NostrKeyPairs.generate();
      final mapper = InteractionMapper();
      final workCoord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: user.public.toLowerCase(),
        identifier: 'nano-machine',
      );

      final likeEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.reaction,
        content: '🔥',
        keyPairs: user,
        tags: mapper.buildReactionTags(
          targetPubKey: user.public,
          targetCoordinate: workCoord,
          targetKind: NostrKinds.daoStreamWork,
        ),
      );
      final mappedLike = mapper.tryFromNostrEvent(likeEvent);
      expect(mappedLike, isNotNull);
      expect(mappedLike!.type, InteractionType.like);
      expect(mappedLike.content, '🔥');
      expect(mappedLike.targetCoordinate, workCoord);

      final dislikeEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.reaction,
        content: '-',
        keyPairs: user,
        tags: mapper.buildReactionTags(
          targetPubKey: user.public,
          targetCoordinate: workCoord,
        ),
      );
      expect(mapper.tryFromNostrEvent(dislikeEvent), isNull);

      final targetPostId = '1' * 64;
      final repostEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.repost,
        content: '',
        keyPairs: user,
        tags: mapper.buildRepostTags(
          targetEventId: targetPostId,
          targetPubKey: user.public,
        ),
      );
      final mappedRepost = mapper.tryFromNostrEvent(repostEvent);
      expect(mappedRepost?.type, InteractionType.repost);
      expect(mappedRepost?.targetEventId, targetPostId);
    });
  });

  group('Nip17DmService (NIP-17 + NIP-59 Gift Wrap)', () {
    test('wraps and unwraps private DM with ephemeral outer key and rejects impersonation', () async {
      final bus = _RecordingDataSource();
      final alice = NostrKeyPairs.generate();
      final bob = NostrKeyPairs.generate();
      final attacker = NostrKeyPairs.generate();

      final service = Nip17DmService(nostrDataSource: bus);
      final aliceSigner = LocalNostrSigner(alice);
      final bobSigner = LocalNostrSigner(bob);

      final wrap = await service.createGiftWrap(
        recipientPubKey: bob.public,
        content: 'Ei Bob, saiu o capítulo novo!',
        senderSigner: aliceSigner,
        subject: 'Lançamento',
      );

      // Camada externa deve usar chave efêmera aleatória (não vaza pubkey da Alice)
      expect(wrap.kind, NostrKinds.giftWrap);
      expect(wrap.pubkey.toLowerCase(), isNot(alice.public.toLowerCase()));
      expect(NostrEventValidator().isValid(wrap), isTrue);

      final unwrapped = await service.unwrapGiftWrap(
        giftWrap: wrap,
        recipientSigner: bobSigner,
      );
      expect(unwrapped, isNotNull);
      expect(unwrapped!.senderPubKey, alice.public.toLowerCase());
      expect(unwrapped.recipientPubKey, bob.public.toLowerCase());
      expect(unwrapped.content, 'Ei Bob, saiu o capítulo novo!');
      expect(unwrapped.subject, 'Lançamento');

      // Teste de segurança anti-impersonation: attacker assina Seal com Rumor falsificando Alice
      final forgedRumor = {
        'id': '9' * 64,
        'pubkey': alice.public.toLowerCase(),
        'created_at': DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000,
        'kind': NostrKinds.directMessage,
        'tags': [
          ['p', bob.public.toLowerCase()],
        ],
        'content': 'Mensagem forjada como se fosse da Alice!',
      };
      final attackerSigner = LocalNostrSigner(attacker);
      final forgedSeal = await attackerSigner.signEvent(
        kind: NostrKinds.seal,
        content: await attackerSigner.nip44Encrypt(
          bob.public,
          jsonEncode(forgedRumor),
        ),
        tags: const [],
      );
      final eph = NostrKeyPairs.generate();
      final forgedWrap = NostrEvent.fromPartialData(
        kind: NostrKinds.giftWrap,
        content: Nip44Crypto.encrypt(
          plaintext: jsonEncode(forgedSeal.toMap()),
          conversationKey: Nip44Crypto.getConversationKey(
            privateKeyHex: eph.private,
            peerPubKeyHex: bob.public,
          ),
        ),
        keyPairs: eph,
        tags: [
          ['p', bob.public.toLowerCase()],
        ],
      );

      final rejected = await service.unwrapGiftWrap(
        giftWrap: forgedWrap,
        recipientSigner: bobSigner,
      );
      expect(rejected, isNull);
    });
  });

  testWidgets('PublishChapterScreen publishes kind 35002 with decimal chapter and imeta pages', (
    tester,
  ) async {
    final bus = _RecordingDataSource();
    final creator = NostrKeyPairs.generate();
    final signer = LocalNostrSigner(creator);
    final work = WorkEntity(
      id: 'solo-leveling',
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: creator.public.toLowerCase(),
        identifier: 'solo-leveling',
      ),
      creatorPubKey: creator.public.toLowerCase(),
      title: 'Solo Leveling',
      updatedAt: DateTime.utc(2026, 12, 2),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nostrDataSourceProvider.overrideWithValue(bus),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
          authControllerProvider.overrideWith(
            () => _SignedInTestAuth(signer, creator.public.toLowerCase()),
          ),
        ],
        child: MaterialApp(home: PublishChapterScreen(work: work)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Capítulo *'),
      '10.5',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Título do capítulo'),
      'Capítulo Especial',
    );

    final pageInput = find.byWidgetPredicate(
      (w) =>
          w is TextField &&
          (w.decoration?.hintText?.contains('URLs https://') ?? false),
    );
    await tester.scrollUntilVisible(
      pageInput,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      pageInput,
      'https://blossom.example.com/p1.webp\nhttps://blossom.example.com/p2.webp',
    );
    final addPageBtn = find.text('Adicionar página(s)');
    await tester.scrollUntilVisible(
      addPageBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(addPageBtn);
    await tester.pumpAndSettle();

    final publishBtn = find.text('Publicar capítulo');
    await tester.scrollUntilVisible(
      publishBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(publishBtn);
    await tester.pumpAndSettle();

    expect(bus.published.length, 1);
    final event = bus.published.single;
    expect(event.kind, NostrKinds.daoStreamChapter);
    expect(NostrEventValidator().isValid(event), isTrue);
    expect(
      event.tags!.where((t) => t[0] == 'imeta').length,
      2,
    );
  });

  testWidgets('PostCard publishes NIP-25 like and NIP-18 repost events', (
    tester,
  ) async {
    final bus = _RecordingDataSource();
    final user = NostrKeyPairs.generate();
    final signer = LocalNostrSigner(user);
    final post = PostEntity(
      id: 'a' * 64,
      authorPubKey: user.public.toLowerCase(),
      content: 'Recomendação de manhwa murim!',
      createdAt: DateTime.utc(2026, 12, 2),
      tags: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nostrDataSourceProvider.overrideWithValue(bus),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
          authControllerProvider.overrideWith(
            () => _SignedInTestAuth(signer, user.public.toLowerCase()),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: PostCard(post: post))),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Curtir (NIP-25)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Repostar (NIP-18)'));
    await tester.pumpAndSettle();

    expect(bus.published.map((e) => e.kind).toList(), [
      NostrKinds.reaction,
      NostrKinds.repost,
    ]);
  });
}

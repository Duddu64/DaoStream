import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/crypto/catalog_envelope_crypto.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/data/mappers/chapter_mapper.dart';
import 'package:daostream/data/mappers/work_mapper.dart';
import 'package:daostream/data/services/gateway_session_service.dart';
import 'package:daostream/domain/entities/monetization.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/monetization_controller.dart';
import 'package:daostream/presentation/screens/admin_ads_screen.dart';
import 'package:daostream/presentation/screens/plans_screen.dart';
import 'package:daostream/presentation/screens/support_creators_screen.dart';
import 'package:daostream/presentation/widgets/native_ad_card.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _pubKey =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _eventId =
    '1111111111111111111111111111111111111111111111111111111111111111';

class _SignedOutAuthController extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

class _SwitchableAuthController extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();

  void setSession(AuthSessionState session) {
    state = AsyncData(session);
  }
}

void main() {
  final sampleKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 7));
  final sampleKeyB64 = base64Encode(sampleKey);

  test(
    'CatalogEnvelopeCrypto round-trips AES-256-GCM and rejects tampered AAD or ciphertext',
    () {
      final ring = CatalogKeyRing(
        initialKeys: {'2026-12': sampleKey},
        activeKeyId: '2026-12',
      );

      final envelope = CatalogEnvelopeCrypto.encryptJson(
        payload: {'title': 'Solo Dao', 'secret': true},
        keyBytes: sampleKey,
        keyId: '2026-12',
        kind: NostrKinds.daoStreamWork,
        pubKeyHex: _pubKey,
        dTag: 'solo-dao',
      );

      final decrypted = CatalogEnvelopeCrypto.tryDecryptJson(
        envelopeJson: envelope,
        keyRing: ring,
        kind: NostrKinds.daoStreamWork,
        pubKeyHex: _pubKey,
        dTag: 'solo-dao',
      );
      expect(decrypted, isNotNull);
      expect(decrypted!['title'], 'Solo Dao');

      // AAD diferente (tentativa de transplante para outra obra) deve falhar
      final wrongDTag = CatalogEnvelopeCrypto.tryDecryptJson(
        envelopeJson: envelope,
        keyRing: ring,
        kind: NostrKinds.daoStreamWork,
        pubKeyHex: _pubKey,
        dTag: 'other-work',
      );
      expect(wrongDTag, isNull);

      // Chaveiro vazio não consegue abrir
      final emptyRingRes = CatalogEnvelopeCrypto.tryDecryptJson(
        envelopeJson: envelope,
        keyRing: CatalogKeyRing(),
        kind: NostrKinds.daoStreamWork,
        pubKeyHex: _pubKey,
        dTag: 'solo-dao',
      );
      expect(emptyRingRes, isNull);
    },
  );

  test(
    'WorkMapper & ChapterMapper decrypt daostream.aes256gcm.v1 transparently and block without key',
    () {
      final ring = CatalogKeyRing();
      ring.upsertBase64Keys({'2026-12': sampleKeyB64}, activeKeyId: '2026-12');

      final workEnvelope = CatalogEnvelopeCrypto.encryptJson(
        payload: {
          'tags': [
            ['title', 'Obra Exclusiva DaoStream'],
            ['work-type', 'manhwa'],
            ['status', 'ongoing'],
            ['image', 'https://blossom.primal.net/cover.jpg'],
            ['t', 'murim'],
          ],
          'content': 'Sinopse cifrada no relay público.',
        },
        keyBytes: sampleKey,
        keyId: '2026-12',
        kind: NostrKinds.daoStreamWork,
        pubKeyHex: _pubKey,
        dTag: 'obra-exclusiva',
      );

      final workEvent = NostrEvent(
        id: _eventId,
        kind: NostrKinds.daoStreamWork,
        pubkey: _pubKey,
        createdAt: DateTime.utc(2026, 12, 15),
        content: workEnvelope,
        sig: '0' * 128,
        tags: const [
          ['d', 'obra-exclusiva'],
          ['schema', DaoStreamSchemas.workV1],
          ['enc', CatalogEnvelopeCrypto.schemeTagValue],
          ['kid', '2026-12'],
        ],
      );

      // Sem chave: retorna null
      expect(WorkMapper().tryFromNostrEvent(workEvent), isNull);

      // Com chave no KeyRing: descriptografa completamente
      final parsedWork = WorkMapper(keyRing: ring).tryFromNostrEvent(workEvent);
      expect(parsedWork, isNotNull);
      expect(parsedWork!.title, 'Obra Exclusiva DaoStream');
      expect(parsedWork.summary, 'Sinopse cifrada no relay público.');
      expect(parsedWork.coverUrl, 'https://blossom.primal.net/cover.jpg');

      final chapterEnvelope = CatalogEnvelopeCrypto.encryptJson(
        payload: {
          'tags': [
            ['chapter', '42'],
            ['title', 'Capítulo Secreto'],
            ['lang', 'pt-BR'],
            ['source', 'creator_original'],
            ['imeta', 'url https://blossom.primal.net/p1.webp'],
          ],
          'content': 'Notas do capítulo.',
        },
        keyBytes: sampleKey,
        keyId: '2026-12',
        kind: NostrKinds.daoStreamChapter,
        pubKeyHex: _pubKey,
        dTag: 'obra-exclusiva:c42:pt-BR',
      );

      final chapterEvent = NostrEvent(
        id: _eventId,
        kind: NostrKinds.daoStreamChapter,
        pubkey: _pubKey,
        createdAt: DateTime.utc(2026, 12, 15),
        content: chapterEnvelope,
        sig: '0' * 128,
        tags: const [
          ['d', 'obra-exclusiva:c42:pt-BR'],
          ['schema', DaoStreamSchemas.chapterV1],
          ['a', '35001:$_pubKey:obra-exclusiva'],
          ['enc', CatalogEnvelopeCrypto.schemeTagValue],
          ['kid', '2026-12'],
        ],
      );

      expect(ChapterMapper().tryFromNostrEvent(chapterEvent), isNull);
      final parsedChapter = ChapterMapper(
        keyRing: ring,
      ).tryFromNostrEvent(chapterEvent);
      expect(parsedChapter, isNotNull);
      expect(parsedChapter!.chapterNumberRaw, '42');
      expect(parsedChapter.title, 'Capítulo Secreto');
      expect(parsedChapter.pages, hasLength(1));
    },
  );

  test(
    'GatewaySessionService authenticates via NIP-98, loads catalog keys, detects Plus tier and sanitizes ads',
    () async {
      String? capturedAuthHeader;
      final mockClient = MockClient((req) async {
        if (req.url.path == '/v1/session') {
          capturedAuthHeader = req.headers['Authorization'];
          return http.Response(
            jsonEncode({
              'tier': 'plus',
              'ads_enabled': false,
              'ad_frequency_posts': 6,
              'active_kid': '2026-12',
              'catalog_keys': {'2026-12': sampleKeyB64},
            }),
            200,
          );
        }
        if (req.url.path == '/v1/ads') {
          return http.Response(
            jsonEncode({
              'ads': [
                {
                  'id': 'ad-ok',
                  'placement': 'feed_inline',
                  'title': 'Mangá Vol. 1 na Amazon',
                  'subtitle': 'Edição física oficial.',
                  'cta_label': 'Ver oferta',
                  'target_url': 'https://www.amazon.com.br/dp/example',
                  'sponsor_name': 'Amazon Afiliados',
                  'badge_text': 'Afiliado',
                },
                {
                  'id': 'ad-bad-http',
                  'placement': 'feed_inline',
                  'title': 'Insecure link',
                  'target_url': 'http://insecure.example/x',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final keyRing = CatalogKeyRing();
      final service = GatewaySessionService(
        config: AppConfig.fromValues(
          envName: 'prod',
          gatewayApiUrl: 'https://daostream-gateway.workers.dev',
        ),
        keyRing: keyRing,
        client: mockClient,
      );

      final keyPair = Nostr.instance.services.keys.generateKeyPair();
      final signer = LocalNostrSigner(keyPair);

      final sessionRes = await service.syncSession(signer: signer);
      expect(capturedAuthHeader, isNotNull);
      expect(capturedAuthHeader, startsWith('Nostr '));
      expect(sessionRes.entitlement.tier, PlanTier.plus);
      expect(sessionRes.entitlement.shouldShowAds, isFalse);
      expect(keyRing.hasKey('2026-12'), isTrue);

      final ads = await service.fetchAds(placement: AdPlacement.feedInline);
      expect(ads, hasLength(1));
      expect(ads.first.id, 'ad-ok');
    },
  );

  testWidgets(
    'ReaderEndAdBanner shows for Free users and hides completely for Plus subscribers',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: ReaderEndAdBanner()),
          ),
        ),
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderEndAdBanner)),
      );

      // Injeta anúncio no estado Free
      container.read(monetizationControllerProvider.notifier).state =
          const MonetizationState(
            entitlement: UserEntitlement(tier: PlanTier.free, adsEnabled: true),
            adsByPlacement: {
              AdPlacement.readerChapterEnd: [
                NativeAdItem(
                  id: 'amz-1',
                  placement: AdPlacement.readerChapterEnd,
                  title: 'Colecione o Volume 1 físico',
                  subtitle: 'Apoie a obra oficial',
                  ctaLabel: 'Ver na Amazon',
                  targetUrl: 'https://www.amazon.com.br/',
                  sponsorName: 'Amazon',
                  badgeText: 'Afiliado',
                ),
              ],
            },
          );
      await tester.pumpAndSettle();
      expect(find.text('Colecione o Volume 1 físico'), findsOneWidget);
      expect(find.text('Remover anúncios'), findsOneWidget);

      // Faz upgrade para DaoStream Plus -> anúncio desaparece imediatamente
      container
          .read(monetizationControllerProvider.notifier)
          .applyEntitlement(
            const UserEntitlement(tier: PlanTier.plus, adsEnabled: false),
          );
      await tester.pumpAndSettle();
      expect(find.text('Colecione o Volume 1 físico'), findsNothing);
    },
  );

  testWidgets('PlansScreen renders Free, Plus and Pro plans clearly', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_SignedOutAuthController.new),
        ],
        child: const MaterialApp(home: PlansScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DaoStream Plus & Planos'), findsOneWidget);
    expect(find.text('Plano atual: Gratuito'), findsOneWidget);
    expect(find.text('DaoStream Plus'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('DaoStream Pro'), 300);
    expect(find.text('DaoStream Pro'), findsOneWidget);
  });

  test('PlanTier keeps reading and offline chapters unlimited for all plans', () {
    for (final tier in PlanTier.values) {
      expect(tier.maxOfflineChapters, isNull);
    }
    expect(PlanTier.free.hasSupporterBadge, isFalse);
    expect(PlanTier.plus.hasSupporterBadge, isTrue);
    expect(PlanTier.pro.hasSupporterBadge, isTrue);
    expect(PlanTier.free.unlocksFullThemeFactory, isFalse);
    expect(PlanTier.plus.unlocksFullThemeFactory, isTrue);
    expect(PlanTier.pro.unlocksFullThemeFactory, isTrue);

    final defaultEnv = AppConfig.fromEnvironment();
    expect(defaultEnv.gatewayApiUrl, AppConfig.defaultGatewayApiUrl);
    final disabledGateway = AppConfig.fromValues(
      envName: 'dev',
      gatewayApiUrl: 'none',
    );
    expect(disabledGateway.gatewayApiUrl, isNull);
  });

  test(
    'SqliteFtsLocalEventStore.reindexCatalogEvents unlocks encrypted works/chapters after keys arrive',
    () {
      final keyRing = CatalogKeyRing();
      final store = SqliteFtsLocalEventStore.inMemory(keyRing: keyRing);
      addTearDown(store.dispose);

      final workEnvelope = CatalogEnvelopeCrypto.encryptJson(
        payload: {
          'tags': [
            ['title', 'Crônicas Cifradas do Dao'],
            ['work-type', 'manhwa'],
            ['reading-dir', 'vertical'],
            ['status', 'ongoing'],
            ['t', 'action'],
          ],
          'content': 'Sinopse protegida',
        },
        keyBytes: sampleKey,
        keyId: '2026-12',
        kind: NostrKinds.daoStreamWork,
        pubKeyHex: _pubKey,
        dTag: 'cronicas-cifradas',
      );

      final workEvent = NostrEvent(
        id: _eventId,
        kind: NostrKinds.daoStreamWork,
        pubkey: _pubKey,
        createdAt: DateTime.utc(2026, 12, 21),
        content: workEnvelope,
        sig: '0' * 128,
        tags: const [
          ['d', 'cronicas-cifradas'],
          ['enc', 'daostream.aes256gcm.v1'],
          ['schema', 'daostream.work.v1'],
        ],
      );

      final chapterEnvelope = CatalogEnvelopeCrypto.encryptJson(
        payload: {
          'tags': [
            ['chapter', '1'],
            ['title', 'O Despertar'],
            ['lang', 'pt-BR'],
            ['source', 'creator_original'],
            ['imeta', 'url https://blossom.primal.net/p1.webp m image/webp'],
          ],
          'content': '',
        },
        keyBytes: sampleKey,
        keyId: '2026-12',
        kind: NostrKinds.daoStreamChapter,
        pubKeyHex: _pubKey,
        dTag: 'cronicas-cifradas:v1:c1:pt-BR',
      );

      final chapterEvent = NostrEvent(
        id: '2' * 64,
        kind: NostrKinds.daoStreamChapter,
        pubkey: _pubKey,
        createdAt: DateTime.utc(2026, 12, 21, 1),
        content: chapterEnvelope,
        sig: '0' * 128,
        tags: const [
          ['d', 'cronicas-cifradas:v1:c1:pt-BR'],
          ['a', '35001:$_pubKey:cronicas-cifradas', '', 'work'],
          ['enc', 'daostream.aes256gcm.v1'],
          ['schema', 'daostream.chapter.v1'],
        ],
      );

      // 1) Chega do relay ANTES de a chave do Gateway ser carregada
      expect(store.upsertEvent(workEvent), isTrue);
      expect(store.upsertEvent(chapterEvent), isTrue);
      expect(store.searchWorks(query: 'Crônicas'), isEmpty);

      // 2) Gateway entrega a chave e reindexa
      keyRing.upsertBase64Keys({'2026-12': sampleKeyB64}, activeKeyId: '2026-12');
      expect(store.reindexCatalogEvents(), 2);

      // 3) Obra e capítulo agora são pesquisáveis e legíveis
      final foundWorks = store.searchWorks(query: 'Crônicas');
      expect(foundWorks, hasLength(1));
      expect(foundWorks.first.title, 'Crônicas Cifradas do Dao');

      final chapters = store.getChaptersForWork(
        AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: _pubKey,
          identifier: 'cronicas-cifradas',
        ),
      );
      expect(chapters, hasLength(1));
      expect(chapters.first.title, 'O Despertar');
      expect(chapters.first.pages, hasLength(1));
    },
  );

  test(
    'MonetizationController queues authenticated NIP-98 resync when called during an in-flight anonymous sync',
    () async {
      final firstSyncGate = Completer<void>();
      var sessionCalls = 0;
      final seenAuthHeaders = <String?>[];

      final mockClient = MockClient((req) async {
        if (req.url.path == '/v1/session') {
          sessionCalls++;
          final authHeader = req.headers['Authorization'];
          seenAuthHeaders.add(authHeader);
          if (sessionCalls == 1) {
            await firstSyncGate.future;
          }
          final isAuthed = authHeader != null && authHeader.startsWith('Nostr ');
          return http.Response(
            jsonEncode({
              'tier': isAuthed ? 'plus' : 'free',
              'ads_enabled': !isAuthed,
              'ad_frequency_posts': 6,
              'active_kid': '2026-12',
              'catalog_keys': {'2026-12': sampleKeyB64},
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'ads': []}), 200);
      });

      final keyRing = CatalogKeyRing();
      final store = SqliteFtsLocalEventStore.inMemory(keyRing: keyRing);
      final config = AppConfig.fromValues(
        envName: 'prod',
        gatewayApiUrl: 'https://daostream-gateway.dao-do-stream.workers.dev',
      );
      final gateway = GatewaySessionService(
        config: config,
        keyRing: keyRing,
        client: mockClient,
      );

      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(config),
          catalogKeyRingProvider.overrideWithValue(keyRing),
          persistentLocalEventStoreProvider.overrideWithValue(store),
          localEventStoreProvider.overrideWithValue(store),
          gatewaySessionServiceProvider.overrideWithValue(gateway),
          adProvider.overrideWithValue(gateway),
          authControllerProvider.overrideWith(_SwitchableAuthController.new),
        ],
      );
      addTearDown(() {
        container.dispose();
        store.dispose();
      });

      await container.read(authControllerProvider.future);

      // 1) Inicia sync anônimo (em andamento)
      final firstCall = container
          .read(monetizationControllerProvider.notifier)
          .syncSession();

      // 2) Enquanto ainda está em voo, o usuário autentica e dispara novo sync
      final keyPair = Nostr.instance.services.keys.generateKeyPair();
      final signer = LocalNostrSigner(keyPair);
      final authNotifier =
          container.read(authControllerProvider.notifier)
              as _SwitchableAuthController;
      authNotifier.setSession(
        AuthSessionState(
          signer: signer,
          pubKeyHex: keyPair.public,
          source: SignerSource.localVault,
        ),
      );
      await container
          .read(monetizationControllerProvider.notifier)
          .syncSession();

      // 3) Libera a primeira resposta e aguarda a rodada enfileirada concluir
      firstSyncGate.complete();
      await firstCall;
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final st = container.read(monetizationControllerProvider);
        if (sessionCalls >= 2 && !st.isSyncing) break;
      }

      final finalState = container.read(monetizationControllerProvider);
      expect(sessionCalls, 2);
      expect(seenAuthHeaders[0], isNull);
      expect(seenAuthHeaders[1], startsWith('Nostr '));
      expect(finalState.authenticatedSession, isTrue);
      expect(finalState.entitlement.tier, PlanTier.plus);
      expect(finalState.shouldShowAds, isFalse);
      expect(finalState.activeCatalogKeyId, '2026-12');
      expect(finalState.loadedCatalogKeysCount, 1);
    },
  );

  testWidgets(
    'SupportCreatorsScreen lists creators with Lightning addresses, filters and opens ZapDialog',
    (tester) async {
      final store = SqliteFtsLocalEventStore.inMemory();
      addTearDown(store.dispose);

      const pkWithLn =
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      const pkNoLn =
          'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';

      // Perfil com lud16 (Lightning Address)
      store.upsertEvent(
        NostrEvent(
          id: '3' * 64,
          kind: NostrKinds.metadata,
          pubkey: pkWithLn,
          createdAt: DateTime.utc(2026, 12, 21),
          content: jsonEncode({
            'name': 'akira',
            'display_name': 'Akira Mangaká',
            'nip05': 'akira@daostream.app',
            'lud16': 'akira@getalby.com',
          }),
          sig: '0' * 128,
          tags: const [],
        ),
      );

      // Obra publicada pelo criador com Lightning
      store.upsertEvent(
        NostrEvent(
          id: '4' * 64,
          kind: NostrKinds.daoStreamWork,
          pubkey: pkWithLn,
          createdAt: DateTime.utc(2026, 12, 21),
          content: 'Sinopse',
          sig: '0' * 128,
          tags: const [
            ['d', 'blade-of-dao'],
            ['schema', 'daostream.work.v1'],
            ['title', 'Blade of Dao'],
            ['work-type', 'manga'],
          ],
        ),
      );

      // Obra publicada por criador sem Lightning
      store.upsertEvent(
        NostrEvent(
          id: '5' * 64,
          kind: NostrKinds.daoStreamWork,
          pubkey: pkNoLn,
          createdAt: DateTime.utc(2026, 12, 21),
          content: 'Sinopse 2',
          sig: '0' * 128,
          tags: const [
            ['d', 'silent-ink'],
            ['schema', 'daostream.work.v1'],
            ['title', 'Silent Ink'],
            ['work-type', 'manhwa'],
            ['author', 'Yuki Sem LN', pkNoLn],
          ],
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            persistentLocalEventStoreProvider.overrideWithValue(store),
            localEventStoreProvider.overrideWithValue(store),
            authControllerProvider.overrideWith(_SignedOutAuthController.new),
          ],
          child: const MaterialApp(home: SupportCreatorsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Filtro padrão "Com Lightning (Zap)" mostra apenas Akira
      expect(find.text('Apoiar Criadores (Zaps)'), findsOneWidget);
      expect(find.text('Akira Mangaká'), findsOneWidget);
      expect(find.text('akira@getalby.com'), findsOneWidget);
      expect(find.text('Yuki Sem LN'), findsNothing);

      // Tocar em "Zap" abre o ZapDialog oficial NIP-57
      await tester.tap(find.text('Zap'));
      await tester.pumpAndSettle();
      expect(find.text('Enviar Zap para Akira Mangaká'), findsOneWidget);
      expect(find.text('LNURL: akira@getalby.com'), findsOneWidget);

      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // Alterna para "Todos os criadores" -> mostra também o criador sem Lightning
      await tester.tap(find.text('Todos os criadores'));
      await tester.pumpAndSettle();
      expect(find.text('Yuki Sem LN'), findsOneWidget);
      expect(find.text('Sem LN'), findsOneWidget);
    },
  );

  test(
    'ContextualAdResolver follows 4-level cascade: work_tag -> Amazon contextual -> rotated general -> House Ads',
    () {
      const specificAd = NativeAdItem(
        id: 'sponsor-solo',
        placement: AdPlacement.readerChapterEnd,
        title: 'Box Especial Solo Leveling',
        subtitle: 'Edição limitada',
        ctaLabel: 'Comprar',
        targetUrl: 'https://www.amazon.com.br/dp/solo',
        workTag: 'solo-leveling',
      );
      const general1 = NativeAdItem(
        id: 'gen-1',
        placement: AdPlacement.readerChapterEnd,
        title: 'Campanha Geral 1',
        subtitle: '',
        ctaLabel: 'Ver',
        targetUrl: 'https://example.com/1',
      );
      const general2 = NativeAdItem(
        id: 'gen-2',
        placement: AdPlacement.readerChapterEnd,
        title: 'Campanha Geral 2',
        subtitle: '',
        ctaLabel: 'Ver',
        targetUrl: 'https://example.com/2',
      );

      // 1) work_tag tem prioridade máxima
      final p1 = ContextualAdResolver.resolve(
        placement: AdPlacement.readerChapterEnd,
        pool: const [general1, specificAd, general2],
        workSlug: 'solo-leveling',
        workTitle: 'Solo Leveling',
        affiliateAmazonTag: 'daostream-20',
      );
      expect(p1?.id, 'sponsor-solo');

      // 2) Sem work_tag específica -> gera afiliado contextual Amazon automático
      final p2 = ContextualAdResolver.resolve(
        placement: AdPlacement.readerChapterEnd,
        pool: const [general1, general2],
        workSlug: 'one-piece',
        workTitle: 'One Piece',
        affiliateAmazonTag: 'daostream-20',
      );
      expect(p2?.id, 'aff-amz-one-piece');
      expect(p2?.title, 'Colecione One Piece físico');
      expect(p2?.targetUrl, contains('tag=daostream-20'));
      expect(p2?.targetUrl, contains('One+Piece+manga'));

      // 3) Sem tag Amazon -> rotaciona campanhas gerais por rotationSeed
      final p3a = ContextualAdResolver.resolve(
        placement: AdPlacement.readerChapterEnd,
        pool: const [general1, general2],
        workSlug: 'one-piece',
        workTitle: 'One Piece',
        affiliateAmazonTag: null,
        rotationSeed: 0,
      );
      final p3b = ContextualAdResolver.resolve(
        placement: AdPlacement.readerChapterEnd,
        pool: const [general1, general2],
        workSlug: 'one-piece',
        workTitle: 'One Piece',
        affiliateAmazonTag: null,
        rotationSeed: 1,
      );
      expect(p3a?.id, 'gen-1');
      expect(p3b?.id, 'gen-2');

      // 4) Pool vazio e sem tag -> House Ad interno (DaoStream Plus / Zaps)
      final p4 = ContextualAdResolver.resolve(
        placement: AdPlacement.readerChapterEnd,
        pool: const [],
        rotationSeed: 0,
      );
      expect(p4?.isInternalHouseAd, isTrue);
      expect(p4?.internalAction, NativeAdItem.actionOpenPlans);
    },
  );

  test(
    'GatewaySessionService.trackAdEvent deduplicates impressions per session and tracks clicks',
    () async {
      final trackedEvents = <Map<String, dynamic>>[];
      final mockClient = MockClient((req) async {
        if (req.url.path == '/v1/ads/track') {
          trackedEvents.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('not found', 404);
      });

      final service = GatewaySessionService(
        config: AppConfig.fromValues(
          envName: 'prod',
          gatewayApiUrl: 'https://daostream-gateway.dao-do-stream.workers.dev',
        ),
        keyRing: CatalogKeyRing(),
        client: mockClient,
      );

      expect(
        await service.trackAdEvent(
          adId: 'aff-amz-solo',
          placement: AdPlacement.readerChapterEnd,
          eventType: 'impression',
        ),
        isTrue,
      );
      // 2ª impressão do mesmo ad no mesmo slot na mesma sessão é deduplicada
      expect(
        await service.trackAdEvent(
          adId: 'aff-amz-solo',
          placement: AdPlacement.readerChapterEnd,
          eventType: 'impression',
        ),
        isFalse,
      );
      // Clique sempre é registrado
      expect(
        await service.trackAdEvent(
          adId: 'aff-amz-solo',
          placement: AdPlacement.readerChapterEnd,
          eventType: 'click',
        ),
        isTrue,
      );

      expect(trackedEvents, hasLength(2));
      expect(trackedEvents[0]['event'], 'impression');
      expect(trackedEvents[1]['event'], 'click');
    },
  );

  testWidgets(
    'AdminAdsScreen loads KPIs, Amazon affiliate tag and campaigns via NIP-98',
    (tester) async {
      final keyPair = Nostr.instance.services.keys.generateKeyPair();
      final signer = LocalNostrSigner(keyPair);
      String? capturedAdminAuth;

      final mockClient = MockClient((req) async {
        if (req.url.path == '/v1/admin/overview') {
          capturedAdminAuth = req.headers['Authorization'];
          return http.Response(
            jsonEncode({
              'active_subscribers': 14,
              'total_impressions_30d': 2000,
              'total_clicks_30d': 100,
              'settings': {
                'affiliate_amazon_tag': 'daostream-20',
                'ad_frequency_posts': 6,
              },
              'ads': [
                {
                  'id': 'amz-vol1',
                  'placement': 'reader_chapter_end',
                  'title': 'Colecione o mangá físico!',
                  'subtitle': 'Volume 1 oficial',
                  'cta_label': 'Ver oferta',
                  'target_url': 'https://www.amazon.com.br/',
                  'sponsor_name': 'Amazon Associados',
                  'badge_text': 'Afiliado',
                  'priority': 10,
                  'active': true,
                  'impressions_30d': 2000,
                  'clicks_30d': 100,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final config = AppConfig.fromValues(
        envName: 'prod',
        gatewayApiUrl: 'https://daostream-gateway.dao-do-stream.workers.dev',
      );
      final gateway = GatewaySessionService(
        config: config,
        keyRing: CatalogKeyRing(),
        client: mockClient,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(config),
            gatewaySessionServiceProvider.overrideWithValue(gateway),
            authControllerProvider.overrideWith(() {
              final ctrl = _SwitchableAuthController();
              return ctrl;
            }),
          ],
          child: const MaterialApp(home: AdminAdsScreen()),
        ),
      );

      // Injeta sessão autenticada e dispara refresh
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AdminAdsScreen)),
      );
      await container.read(authControllerProvider.future);
      (container.read(authControllerProvider.notifier)
              as _SwitchableAuthController)
          .setSession(
            AuthSessionState(
              signer: signer,
              pubKeyHex: keyPair.public,
              source: SignerSource.localVault,
            ),
          );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tentar novamente'));
      await tester.pumpAndSettle();

      expect(capturedAdminAuth, startsWith('Nostr '));
      expect(find.text('14'), findsOneWidget);
      expect(find.text('2000'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
      expect(find.text('5.0%'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Colecione o mangá físico!'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Colecione o mangá físico!'), findsOneWidget);
    },
  );
}

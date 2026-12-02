import 'dart:async';
import 'dart:convert';

import 'package:daostream/core/nostr/nip44_crypto.dart';
import 'package:daostream/core/nostr/nostr_event_validator.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/datasources/nostr_data_source.dart';
import 'package:daostream/data/repositories/library_repository.dart';
import 'package:daostream/data/services/nip46_bunker_signer.dart';
import 'package:daostream/data/services/zap_service.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/screens/publish_work_screen.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _InMemoryRelayBusDataSource implements INostrDataSource {
  final StreamController<NostrEvent> _bus =
      StreamController<NostrEvent>.broadcast();
  final List<NostrEvent> published = <NostrEvent>[];
  void Function(NostrEvent event)? onPublished;

  @override
  Future<void> initRelays({List<String>? relaysUrl}) async {}

  @override
  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters) {
    return Stream<NostrEvent>.multi((controller) {
      for (final existing in List<NostrEvent>.of(published)) {
        if (_matchesAny(existing, filters)) controller.add(existing);
      }
      final sub = _bus.stream.listen((event) {
        if (_matchesAny(event, filters) && !controller.isClosed) {
          controller.add(event);
        }
      });
      controller.onCancel = sub.cancel;
    });
  }

  bool _matchesAny(NostrEvent event, List<NostrFilter> filters) {
    return filters.any((f) {
      if (f.kinds != null && !f.kinds!.contains(event.kind)) return false;
      if (f.authors != null &&
          !f.authors!.contains(event.pubkey.toLowerCase())) {
        return false;
      }
      return true;
    });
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
  }) async {
    final event = await signer.signEvent(
      kind: kind,
      content: content,
      tags: tags,
      createdAt: createdAt,
    );
    await publishSignedEvent(event);
    return event;
  }

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {
    published.add(event);
    _bus.add(event);
    if (onPublished != null) {
      Future<void>.microtask(() => onPublished?.call(event));
    }
  }

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) async {}

  Future<void> dispose() => _bus.close();
}

class _FakeSignedInAuthController extends AuthController {
  final NostrSigner _signer;
  final String _pubkey;

  _FakeSignedInAuthController(this._signer, this._pubkey);

  @override
  Future<AuthSessionState> build() async => AuthSessionState(
    signer: _signer,
    pubKeyHex: _pubkey,
    npub: Nip19Helper.tryEncodeNpub(_pubkey),
    source: SignerSource.localVault,
  );
}

void main() {
  group('NIP-44 v2 Crypto', () {
    test('calcPaddedLen matches official NIP-44 v2 specification', () {
      expect(Nip44Crypto.calcPaddedLen(1), 32);
      expect(Nip44Crypto.calcPaddedLen(32), 32);
      expect(Nip44Crypto.calcPaddedLen(33), 64);
      expect(Nip44Crypto.calcPaddedLen(65), 96);
      expect(Nip44Crypto.calcPaddedLen(256), 256);
      expect(Nip44Crypto.calcPaddedLen(257), 320);
      expect(Nip44Crypto.calcPaddedLen(513), 640);
    });

    test('derives symmetric conversation keys and round-trips encrypt/decrypt', () async {
      final alice = NostrKeyPairs.generate();
      final bob = NostrKeyPairs.generate();

      final convAB = Nip44Crypto.getConversationKey(
        privateKeyHex: alice.private,
        peerPubKeyHex: bob.public,
      );
      final convBA = Nip44Crypto.getConversationKey(
        privateKeyHex: bob.private,
        peerPubKeyHex: alice.public,
      );
      expect(convAB, equals(convBA));

      final aliceSigner = LocalNostrSigner(alice);
      final bobSigner = LocalNostrSigner(bob);

      const secretMessage = 'Progresso: 나 혼자만 레벨업 — Cap. 120 (ação) 📖';
      final ciphertext = await aliceSigner.nip44Encrypt(
        bob.public,
        secretMessage,
      );
      final decrypted = await bobSigner.nip44Decrypt(alice.public, ciphertext);
      expect(decrypted, secretMessage);

      // Adulteração de 1 byte no payload deve falhar na verificação MAC
      final bytes = base64Decode(ciphertext);
      bytes[bytes.length - 1] ^= 0x01;
      final tampered = base64Encode(bytes);
      expect(
        () => bobSigner.nip44Decrypt(alice.public, tampered),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Encrypted NIP-78 (kind 30078) Reading Progress', () {
    test('encrypts progress with NIP-44 without leaking work coordinate in tags', () async {
      final bus = _InMemoryRelayBusDataSource();
      addTearDown(bus.dispose);

      final user = NostrKeyPairs.generate();
      final signer = LocalNostrSigner(user);
      final repo = LibraryRepository(
        nostrDataSource: bus,
        localStore: IndexedLocalEventStore(),
      );

      final workCoord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: user.public.toLowerCase(),
        identifier: 'secret-manhwa-slug',
      );
      final progress = ReadingProgressEntity(
        workCoordinate: workCoord,
        lastChapterNumber: '42.5',
        currentPage: 19,
        scrollRatio: 0.85,
        readChapters: const {'1', '42.5'},
        updatedAt: DateTime.utc(2026, 12, 2, 10, 0),
      );

      await repo.saveReadingProgress(progress: progress, signer: signer);
      expect(bus.published.length, 1);

      final publishedEvent = bus.published.single;
      expect(publishedEvent.kind, NostrKinds.appSpecificData);
      expect(publishedEvent.content, isNot(contains('secret-manhwa-slug')));
      expect(
        publishedEvent.tags!.any((t) => t[0] == 'a'),
        isFalse,
      );

      final restored = await repo.listenToReadingProgress(signer).first;
      expect(restored.workCoordinate, workCoord);
      expect(restored.lastChapterNumber, '42.5');
      expect(restored.currentPage, 19);
      expect(restored.readChapters, contains('42.5'));
    });
  });

  group('NIP-46 Bunker Remote Signer', () {
    test('parses bunker:// URI and completes connect, get_public_key, and sign_event RPCs', () async {
      final remoteBunkerKeys = NostrKeyPairs.generate();
      final remotePub = remoteBunkerKeys.public.toLowerCase();

      final uri = BunkerConnectionUri.tryParse(
        'bunker://$remotePub?relay=wss://relay.nsec.app&secret=topsecret',
      );
      expect(uri, isNotNull);
      expect(uri!.remoteSignerPubKey, remotePub);
      expect(uri.relays, ['wss://relay.nsec.app']);
      expect(uri.secret, 'topsecret');
      expect(BunkerConnectionUri.tryParse('bunker://$remotePub?relay=ws://bad'), isNull);

      final bus = _InMemoryRelayBusDataSource();
      addTearDown(bus.dispose);

      final bunkerSigner = Nip46BunkerSigner(
        connection: uri,
        nostrDataSource: bus,
        rpcTimeout: const Duration(seconds: 3),
      );
      addTearDown(bunkerSigner.dispose);

      // Simula um servidor Bunker remoto respondendo aos eventos kind: 24133
      bus.onPublished = (event) {
        if (event.kind != NostrKinds.nip46NostrConnect ||
            event.pubkey.toLowerCase() == remotePub) {
          return;
        }
        final convKey = Nip44Crypto.getConversationKey(
          privateKeyHex: remoteBunkerKeys.private,
          peerPubKeyHex: event.pubkey,
        );
        final req = jsonDecode(
          Nip44Crypto.decrypt(payload: event.content!, conversationKey: convKey),
        ) as Map<String, dynamic>;

        final method = req['method'] as String;
        final id = req['id'] as String;
        final params = (req['params'] as List).cast<String>();

        String result;
        if (method == 'connect') {
          result = 'ack';
        } else if (method == 'get_public_key') {
          result = remotePub;
        } else if (method == 'sign_event') {
          final unsigned = jsonDecode(params.first) as Map<String, dynamic>;
          final signed = NostrEvent.fromPartialData(
            kind: unsigned['kind'] as int,
            content: unsigned['content'] as String,
            keyPairs: remoteBunkerKeys,
            tags: (unsigned['tags'] as List)
                .map((t) => (t as List).map((e) => e.toString()).toList())
                .toList(),
          );
          result = jsonEncode(signed.toMap());
        } else {
          result = '';
        }

        final respEncrypted = Nip44Crypto.encrypt(
          plaintext: jsonEncode({'id': id, 'result': result}),
          conversationKey: convKey,
        );
        final respEvent = NostrEvent.fromPartialData(
          kind: NostrKinds.nip46NostrConnect,
          content: respEncrypted,
          keyPairs: remoteBunkerKeys,
          tags: [
            ['p', event.pubkey.toLowerCase()],
          ],
        );
        bus.publishSignedEvent(respEvent);
      };

      await bunkerSigner.connect();
      expect(await bunkerSigner.getPublicKey(), remotePub);

      final signed = await bunkerSigner.signEvent(
        kind: NostrKinds.shortTextNote,
        content: 'Assinado remotamente via NIP-46!',
        tags: const [
          ['t', 'manhua'],
        ],
      );
      expect(NostrEventValidator().isValid(signed), isTrue);
      expect(signed.pubkey.toLowerCase(), remotePub);
    });
  });

  group('NIP-57 ZapService', () {
    test('requests BOLT-11 invoice with signed kind 9734 and verifies genuine kind 9735 receipt', () async {
      final sender = NostrKeyPairs.generate();
      final recipient = NostrKeyPairs.generate();
      final lnurlServer = NostrKeyPairs.generate();
      final attacker = NostrKeyPairs.generate();

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/.well-known/lnurlp/creator') {
          return http.Response(
            jsonEncode({
              'callback': 'https://wallet.example.com/lnurlp/creator/cb',
              'minSendable': 1000,
              'maxSendable': 100000000,
              'allowsNostr': true,
              'nostrPubkey': lnurlServer.public.toLowerCase(),
            }),
            200,
          );
        }
        if (request.url.path == '/lnurlp/creator/cb') {
          expect(request.url.queryParameters['amount'], '21000');
          expect(request.url.queryParameters['nostr'], isNotNull);
          return http.Response(
            jsonEncode({'pr': 'lnbc210n1p0mockinvoice'}),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final zapService = ZapService(httpClient: mockHttp);
      final invoice = await zapService.requestZapInvoice(
        recipientPubKey: recipient.public,
        lud16: 'creator@wallet.example.com',
        amountSats: 21,
        signer: LocalNostrSigner(sender),
        relays: const ['wss://relay.damus.io'],
        comment: 'Capítulo excelente!',
      );

      expect(invoice.bolt11, 'lnbc210n1p0mockinvoice');
      expect(NostrEventValidator().isValid(invoice.zapRequestEvent), isTrue);

      // Recibo legítimo assinado pelo servidor LNURL
      final validReceipt = NostrEvent.fromPartialData(
        kind: NostrKinds.zapReceipt,
        content: '',
        keyPairs: lnurlServer,
        tags: [
          ['p', recipient.public.toLowerCase()],
          ['bolt11', invoice.bolt11],
          ['description', jsonEncode(invoice.zapRequestEvent.toMap())],
        ],
      );

      final verified = zapService.verifyZapReceipt(
        receiptEvent: validReceipt,
        expectedLnurlNostrPubKey: lnurlServer.public,
      );
      expect(verified, isNotNull);
      expect(verified!.amountSats, 21);
      expect(verified.senderPubKey, sender.public.toLowerCase());
      expect(verified.comment, 'Capítulo excelente!');

      // Recibo forjado por um atacante com outra pubkey deve ser rejeitado
      final spoofedReceipt = NostrEvent.fromPartialData(
        kind: NostrKinds.zapReceipt,
        content: '',
        keyPairs: attacker,
        tags: [
          ['p', recipient.public.toLowerCase()],
          ['bolt11', invoice.bolt11],
          ['description', jsonEncode(invoice.zapRequestEvent.toMap())],
        ],
      );
      expect(
        zapService.verifyZapReceipt(
          receiptEvent: spoofedReceipt,
          expectedLnurlNostrPubKey: lnurlServer.public,
        ),
        isNull,
      );
    });
  });

  testWidgets('PublishWorkScreen validates inputs and publishes kind 35001 work', (
    tester,
  ) async {
    final bus = _InMemoryRelayBusDataSource();
    addTearDown(bus.dispose);

    final creator = NostrKeyPairs.generate();
    final signer = LocalNostrSigner(creator);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nostrDataSourceProvider.overrideWithValue(bus),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
          authControllerProvider.overrideWith(
            () => _FakeSignedInAuthController(
              signer,
              creator.public.toLowerCase(),
            ),
          ),
        ],
        child: const MaterialApp(home: PublishWorkScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Preenche título e sinopse válidos
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Título principal *'),
      'Chronicles of the Heavenly Demon',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Sinopse *'),
      'Um discípulo reencarna no culto demoníaco em busca de vingança.',
    );

    final submitBtn = find.text('Publicar obra');
    await tester.scrollUntilVisible(
      submitBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(submitBtn);
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(bus.published.length, 1);
    expect(bus.published.single.kind, NostrKinds.daoStreamWork);
    expect(NostrEventValidator().isValid(bus.published.single), isTrue);
  });
}

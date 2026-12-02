import 'dart:convert';
import 'dart:typed_data';

import 'package:daostream/core/nostr/nostr_event_validator.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/services/blossom_client.dart';
import 'package:daostream/data/services/nip05_verifier.dart';
import 'package:daostream/data/services/outbox_router.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Nip05Verifier', () {
    test('verifies matching pubkey, parses relay hints, and rejects redirects', () async {
      final keyPair = NostrKeyPairs.generate();
      final pubkey = keyPair.public.toLowerCase();
      var calls = 0;

      final mockClient = MockClient((request) async {
        calls++;
        expect(request.followRedirects, isFalse);
        if (request.url.host == 'daostream.app') {
          return http.Response(
            jsonEncode({
              'names': {'alice': pubkey},
              'relays': {
                pubkey: ['wss://relay.daostream.app'],
              },
            }),
            200,
          );
        }
        return http.Response('', 302);
      });

      final verifier = Nip05Verifier(httpClient: mockClient);

      final ok = await verifier.verify(
        nip05: 'alice@daostream.app',
        expectedPubKey: pubkey,
      );
      expect(ok.isVerified, isTrue);
      expect(ok.relayHints, ['wss://relay.daostream.app']);

      // Cache hit não dispara nova chamada HTTP
      final cached = await verifier.verify(
        nip05: 'alice@daostream.app',
        expectedPubKey: pubkey,
      );
      expect(cached.isVerified, isTrue);
      expect(calls, 1);

      // Redirect 302 deve falhar conforme NIP-05
      final redirected = await verifier.verify(
        nip05: 'bob@redirect.example.com',
        expectedPubKey: pubkey,
      );
      expect(redirected.isVerified, isFalse);
    });
  });

  group('BlossomClient', () {
    test('uploads with signed kind 24242 auth header and mirrors fallbacks', () async {
      final keyPair = NostrKeyPairs.generate();
      final signer = LocalNostrSigner(keyPair);
      final validator = NostrEventValidator();
      final payload = Uint8List.fromList(utf8.encode('fake-webp-image-bytes'));
      String? capturedAuthHeader;

      final mockClient = MockClient((request) async {
        expect(request.method, 'PUT');
        expect(request.url.path, '/upload');
        capturedAuthHeader = request.headers['Authorization'];
        final hash = request.headers['X-SHA-256']!;
        return http.Response(
          jsonEncode({'url': 'https://${request.url.host}/$hash.webp'}),
          200,
        );
      });

      final blossom = BlossomClient(httpClient: mockClient);
      final asset = await blossom.uploadMedia(
        bytes: payload,
        mimeType: 'image/webp',
        serverUrls: const [
          'https://blossom1.example.com',
          'https://blossom2.example.com',
        ],
        signer: signer,
        width: 800,
        height: 1200,
      );

      expect(asset.sha256, blossom.computeSha256Hex(payload));
      expect(asset.url, 'https://blossom1.example.com/${asset.sha256}.webp');
      expect(
        asset.fallbackUrls,
        ['https://blossom2.example.com/${asset.sha256}.webp'],
      );

      // Valida criptograficamente o evento kind 24242 no header Authorization
      expect(capturedAuthHeader, startsWith('Nostr '));
      final decodedJson = jsonDecode(
        utf8.decode(base64Decode(capturedAuthHeader!.substring(6))),
      ) as Map<String, dynamic>;
      final authEvent = NostrEvent(
        id: decodedJson['id'] as String,
        kind: decodedJson['kind'] as int,
        pubkey: decodedJson['pubkey'] as String,
        content: decodedJson['content'] as String,
        sig: decodedJson['sig'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (decodedJson['created_at'] as int) * 1000,
          isUtc: true,
        ),
        tags: (decodedJson['tags'] as List)
            .map((e) => (e as List).map((x) => x.toString()).toList())
            .toList(),
      );
      expect(authEvent.kind, NostrKinds.blossomAuth);
      expect(validator.isValid(authEvent), isTrue);

      final candidates = blossom.resolveCandidateUrls(
        asset,
        extraBlossomServers: const ['https://mirror3.example.com'],
      );
      expect(candidates, [
        'https://blossom1.example.com/${asset.sha256}.webp',
        'https://blossom2.example.com/${asset.sha256}.webp',
        'https://mirror3.example.com/${asset.sha256}.webp',
      ]);
    });
  });

  group('OutboxRouter', () {
    test('routes reads to author write-relays and writes to outbox + recipient inbox', () {
      final store = IndexedLocalEventStore();
      final authorA = NostrKeyPairs.generate();
      final authorB = NostrKeyPairs.generate();
      final unknown = NostrKeyPairs.generate();

      store.upsertEvent(
        NostrEvent.fromPartialData(
          kind: NostrKinds.relayList,
          content: '',
          keyPairs: authorA,
          tags: const [
            ['r', 'wss://outbox-a.example.com', 'write'],
            ['r', 'wss://inbox-a.example.com', 'read'],
          ],
        ),
      );
      store.upsertEvent(
        NostrEvent.fromPartialData(
          kind: NostrKinds.relayList,
          content: '',
          keyPairs: authorB,
          tags: const [
            ['r', 'wss://outbox-a.example.com', 'write'],
            ['r', 'wss://inbox-b.example.com', 'read'],
          ],
        ),
      );

      final router = OutboxRouter(
        store,
        bootstrapRelays: const ['wss://bootstrap.example.com'],
      );

      final readRelays = router.selectReadRelaysForAuthors([
        authorA.public,
        authorB.public,
      ]);
      expect(readRelays, ['wss://outbox-a.example.com']);

      final readWithFallback = router.selectReadRelaysForAuthors([
        authorA.public,
        unknown.public,
      ]);
      expect(
        readWithFallback,
        ['wss://outbox-a.example.com', 'wss://bootstrap.example.com'],
      );

      final writeRelays = router.selectWriteRelaysForPublish(
        authorPubKey: authorA.public,
        taggedPubKeys: [authorB.public],
      );
      expect(writeRelays, [
        'wss://outbox-a.example.com',
        'wss://inbox-b.example.com',
      ]);
    });
  });
}

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const validPubkey =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const validEvent1 =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const validEvent2 =
      '2222222222222222222222222222222222222222222222222222222222222222';
  const validEvent3 =
      '3333333333333333333333333333333333333333333333333333333333333333';

  group('AddressableCoordinate', () {
    test('parses valid coordinate and preserves colons inside d-tag', () {
      final coord = AddressableCoordinate.tryParse(
        '${NostrKinds.daoStreamWork}:$validPubkey:solo-leveling:v1:pt-BR',
      );

      expect(coord, isNotNull);
      expect(coord!.kind, NostrKinds.daoStreamWork);
      expect(coord.pubkey, validPubkey);
      expect(coord.identifier, 'solo-leveling:v1:pt-BR');
      expect(
        coord.toTagValue(),
        '${NostrKinds.daoStreamWork}:$validPubkey:solo-leveling:v1:pt-BR',
      );
    });

    test('rejects non-addressable kind, invalid pubkey, or empty identifier', () {
      expect(AddressableCoordinate.tryParse('1:$validPubkey:slug'), isNull);
      expect(AddressableCoordinate.tryParse('35001:shortpubkey:slug'), isNull);
      expect(AddressableCoordinate.tryParse('35001:$validPubkey:'), isNull);
    });
  });

  group('Nip10ReplyRefs', () {
    test('prioritizes explicit root, reply, and mention markers', () {
      final refs = Nip10ReplyRefs.parse([
        ['e', validEvent1, '', 'root'],
        ['e', validEvent3, '', 'mention'],
        ['e', validEvent2, 'wss://nos.lol', 'reply'],
      ]);

      expect(refs.rootEventId, validEvent1);
      expect(refs.replyToEventId, validEvent2);
      expect(refs.mentionEventIds, [validEvent3]);
    });

    test('handles positional fallback when markers are absent', () {
      final single = Nip10ReplyRefs.parse([
        ['e', validEvent1],
      ]);
      expect(single.rootEventId, validEvent1);
      expect(single.replyToEventId, validEvent1);

      final multi = Nip10ReplyRefs.parse([
        ['e', validEvent1],
        ['e', validEvent2],
        ['e', validEvent3],
      ]);
      expect(multi.rootEventId, validEvent1);
      expect(multi.replyToEventId, validEvent3);
      expect(multi.mentionEventIds, [validEvent2]);
    });
  });

  group('NostrUrlValidator', () {
    test('accepts valid public https URLs', () {
      expect(
        NostrUrlValidator.sanitizeHttpsUrl('https://blossom.example.com/a.webp'),
        'https://blossom.example.com/a.webp',
      );
    });

    test('rejects insecure schemes, credentials, and private/local hosts', () {
      expect(NostrUrlValidator.sanitizeHttpsUrl('http://example.com/a.png'), isNull);
      expect(NostrUrlValidator.sanitizeHttpsUrl('javascript:alert(1)'), isNull);
      expect(NostrUrlValidator.sanitizeHttpsUrl('file:///etc/passwd'), isNull);
      expect(NostrUrlValidator.sanitizeHttpsUrl('https://localhost/cover.jpg'), isNull);
      expect(NostrUrlValidator.sanitizeHttpsUrl('https://127.0.0.1/cover.jpg'), isNull);
      expect(NostrUrlValidator.sanitizeHttpsUrl('https://192.168.0.1/cover.jpg'), isNull);
      expect(NostrUrlValidator.sanitizeHttpsUrl('https://user:pass@example.com/a.png'), isNull);
    });
  });

  group('Nip19Helper', () {
    test('encodes npub and round-trips nsec', () {
      final keyPair = NostrKeyPairs.generate();
      final npub = Nip19Helper.tryEncodeNpub(keyPair.public);
      final nsec = Nip19Helper.tryEncodeNsec(keyPair.private);

      expect(npub, isNotNull);
      expect(npub!.startsWith('npub1'), isTrue);
      expect(nsec, isNotNull);
      expect(nsec!.startsWith('nsec1'), isTrue);
      expect(Nip19Helper.tryDecodeNsec(nsec), keyPair.private.toLowerCase());
      expect(Nip19Helper.formatShortPubKey(keyPair.public), contains('...'));
    });
  });
}

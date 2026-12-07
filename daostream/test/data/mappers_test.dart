import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/data/mappers/post_mapper.dart';
import 'package:daostream/data/mappers/work_mapper.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late NostrKeyPairs keyPair;
  const workPubkey =
      'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const rootId =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const replyId =
      '2222222222222222222222222222222222222222222222222222222222222222';

  setUp(() {
    keyPair = NostrKeyPairs.generate();
  });

  group('PostMapper', () {
    final mapper = PostMapper();

    test('maps kind 35001 work ref, NIP-10 refs, NIP-36 spoiler, and dedups tags', () {
      final event = NostrEvent.fromPartialData(
        kind: NostrKinds.shortTextNote,
        content: 'O final do capítulo 120 foi insano!',
        keyPairs: keyPair,
        tags: const [
          ['t', 'Manhua'],
          ['t', 'manhua'],
          ['t', 'Murim'],
          ['e', rootId, '', 'root'],
          ['e', replyId, '', 'reply'],
          ['a', '${NostrKinds.followSets}:$workPubkey:should-be-ignored'],
          ['a', '${NostrKinds.daoStreamWork}:$workPubkey:nano-machine'],
          ['content-warning', 'spoiler: cap 120'],
        ],
      );

      final post = mapper.tryFromNostrEvent(event);
      expect(post, isNotNull);
      expect(post!.rootEventId, rootId);
      expect(post.replyToEventId, replyId);
      expect(post.referencedWorkCoordinate?.kind, NostrKinds.daoStreamWork);
      expect(post.referencedWorkCoordinate?.pubkey, workPubkey);
      expect(post.referencedWorkCoordinate?.identifier, 'nano-machine');
      expect(post.referencedManhuaId, 'nano-machine');
      expect(post.spoilerWarning, 'spoiler: cap 120');
      expect(post.tags.map((t) => t.name).toList(), ['manhua', 'murim']);
    });

    test('returns null for malformed events instead of throwing', () {
      const malformed = NostrEvent(
        id: null,
        kind: 1,
        content: null,
        sig: null,
        pubkey: 'invalid',
        createdAt: null,
        tags: null,
      );

      expect(mapper.tryFromNostrEvent(malformed), isNull);
    });
  });

  group('WorkMapper defensive parsing', () {
    final mapper = WorkMapper();

    test('sanitizes cover URL, drops unsafe schemes, and defaults invalid status', () {
      final safeEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'Sinopse',
        keyPairs: keyPair,
        tags: const [
          ['d', 'omniscient-reader'],
          ['title', 'Omniscient Reader'],
          ['image', 'https://blossom.example.com/cover.webp'],
          ['status', 'completed'],
          ['t', 'Action'],
          ['t', 'action'],
        ],
      );

      final work = mapper.tryFromNostrEvent(safeEvent);
      expect(work, isNotNull);
      expect(work!.id, 'omniscient-reader');
      expect(
        work.coordinate.toTagValue(),
        '${NostrKinds.daoStreamWork}:${keyPair.public.toLowerCase()}:omniscient-reader',
      );
      expect(work.coverUrl, 'https://blossom.example.com/cover.webp');
      expect(work.status, WorkStatus.completed);
      expect(work.genres.length, 1);

      final unsafeImageEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'Sinopse',
        keyPairs: keyPair,
        tags: const [
          ['d', 'bad-cover'],
          ['image', 'javascript:alert(1)'],
          ['status', 'invalid-status'],
        ],
      );

      final unsafeWork = mapper.tryFromNostrEvent(unsafeImageEvent);
      expect(unsafeWork, isNotNull);
      expect(unsafeWork!.coverUrl, isEmpty);
      expect(unsafeWork.status, WorkStatus.ongoing);
    });
  });
}

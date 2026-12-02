import 'dart:convert';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('IndexedLocalEventStore', () {
    late IndexedLocalEventStore store;
    late NostrKeyPairs authorA;
    late NostrKeyPairs authorB;

    setUp(() {
      store = IndexedLocalEventStore();
      authorA = NostrKeyPairs.generate();
      authorB = NostrKeyPairs.generate();
    });

    test('resolves replaceable and addressable events by latest createdAt', () {
      final oldProfile = NostrEvent.fromPartialData(
        kind: NostrKinds.metadata,
        content: jsonEncode({'name': 'old_name'}),
        keyPairs: authorA,
        createdAt: DateTime.utc(2026, 12, 1, 10, 0),
      );
      final newProfile = NostrEvent.fromPartialData(
        kind: NostrKinds.metadata,
        content: jsonEncode({'name': 'new_name'}),
        keyPairs: authorA,
        createdAt: DateTime.utc(2026, 12, 1, 11, 0),
      );

      expect(store.upsertEvent(newProfile), isTrue);
      expect(store.upsertEvent(oldProfile), isFalse); // mais antigo ignorado
      expect(store.getProfile(authorA.public)?.name, 'new_name');

      final workV1 = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'v1',
        keyPairs: authorA,
        createdAt: DateTime.utc(2026, 12, 1, 10, 0),
        tags: const [
          ['d', 'return-of-mount-hua'],
          ['title', 'Mount Hua v1'],
          ['work-type', 'manhwa'],
          ['t', 'murim'],
        ],
      );
      final workV2 = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'v2',
        keyPairs: authorA,
        createdAt: DateTime.utc(2026, 12, 1, 12, 0),
        tags: const [
          ['d', 'return-of-mount-hua'],
          ['title', 'Return of the Blossoming Blade'],
          ['work-type', 'manhwa'],
          ['t', 'murim'],
          ['t', 'Ação'],
        ],
      );

      store.upsertEvent(workV1);
      store.upsertEvent(workV2);

      final coord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: authorA.public.toLowerCase(),
        identifier: 'return-of-mount-hua',
      );
      expect(store.getWork(coord)?.title, 'Return of the Blossoming Blade');
    });

    test('honors NIP-09 deletions only from original author and blocks spoofed deletions', () {
      final workCoord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: authorA.public.toLowerCase(),
        identifier: 'secret-work',
      );
      final workEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'Sinopse',
        keyPairs: authorA,
        createdAt: DateTime.utc(2026, 12, 1, 10, 0),
        tags: const [
          ['d', 'secret-work'],
          ['title', 'Obra Original'],
        ],
      );
      store.upsertEvent(workEvent);
      expect(store.getWork(workCoord), isNotNull);

      // Ataque: authorB tenta deletar evento do authorA
      final spoofedDeletion = NostrEvent.fromPartialData(
        kind: NostrKinds.eventDeletion,
        content: 'tentativa de vandalismo',
        keyPairs: authorB,
        createdAt: DateTime.utc(2026, 12, 1, 11, 0),
        tags: [
          ['e', workEvent.id!],
          ['a', workCoord.toTagValue()],
        ],
      );
      store.upsertEvent(spoofedDeletion);
      expect(store.getWork(workCoord), isNotNull);

      // Deleção legítima do próprio authorA
      final validDeletion = NostrEvent.fromPartialData(
        kind: NostrKinds.eventDeletion,
        content: 'removido pelo autor',
        keyPairs: authorA,
        createdAt: DateTime.utc(2026, 12, 1, 12, 0),
        tags: [
          ['a', workCoord.toTagValue()],
        ],
      );
      store.upsertEvent(validDeletion);
      expect(store.getWork(workCoord), isNull);

      // Re-inserir versão antiga após deleção continua bloqueado
      expect(store.upsertEvent(workEvent), isFalse);
    });

    test('searches works with accent-insensitive ranking, filters NSFW, and computes ratings', () {
      final sfwWork = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'Cultivo e artes marciais.',
        keyPairs: authorA,
        tags: const [
          ['d', 'martial-peak'],
          ['title', 'Martial Peak'],
          ['alt-title', 'Pico Marcial', 'pt-BR'],
          ['work-type', 'manhua'],
          ['t', 'cultivation'],
          ['t', 'Ação'],
        ],
      );
      final nsfwWork = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'Conteúdo adulto',
        keyPairs: authorA,
        tags: const [
          ['d', 'adult-work'],
          ['title', 'Martial Adult'],
          ['work-type', 'manga'],
          ['content-warning', 'nsfw'],
        ],
      );

      store.upsertEvent(sfwWork);
      store.upsertEvent(nsfwWork);

      final searchDefault = store.searchWorks(query: 'pico marcial');
      expect(searchDefault.map((w) => w.id).toList(), ['martial-peak']);

      final byGenre = store.searchWorks(genreSlug: 'action');
      expect(byGenre.map((w) => w.id).toList(), ['martial-peak']);

      final withNsfw = store.searchWorks(query: 'martial', includeNsfw: true);
      expect(withNsfw.length, 2);

      // Rating summary deduplica 1 voto por autor
      final workCoord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: authorA.public.toLowerCase(),
        identifier: 'martial-peak',
      );
      store.upsertEvent(
        NostrEvent.fromPartialData(
          kind: NostrKinds.daoStreamReview,
          content: 'Bom',
          keyPairs: authorA,
          tags: [
            ['d', 'review:${workCoord.toTagValue()}'],
            ['a', workCoord.toTagValue()],
            ['rating', '8.0', '10'],
          ],
        ),
      );
      store.upsertEvent(
        NostrEvent.fromPartialData(
          kind: NostrKinds.daoStreamReview,
          content: 'Ótimo',
          keyPairs: authorB,
          tags: [
            ['d', 'review:${workCoord.toTagValue()}'],
            ['a', workCoord.toTagValue()],
            ['rating', '10.0', '10'],
          ],
        ),
      );

      final summary = store.getWorkRatingSummary(workCoord);
      expect(summary.count, 2);
      expect(summary.average, closeTo(9.0, 0.001));

      // Snapshot export/import restaura o catálogo
      store.setLastSeen('works', DateTime.utc(2026, 12, 1, 15, 0));
      final snapshot = store.exportSnapshotJson();

      final restoredStore = IndexedLocalEventStore();
      expect(restoredStore.importSnapshotJson(snapshot), greaterThanOrEqualTo(4));
      expect(restoredStore.getWork(workCoord)?.title, 'Martial Peak');
      expect(restoredStore.getLastSeen('works'), DateTime.utc(2026, 12, 1, 15, 0));
    });
  });
}

import 'dart:io';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/datasources/cache_persistence_io.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/data/mappers/chapter_comment_mapper.dart';
import 'package:daostream/data/mappers/chapter_mapper.dart';
import 'package:daostream/data/mappers/moderation_mapper.dart';
import 'package:daostream/data/mappers/reading_list_mapper.dart';
import 'package:daostream/data/mappers/review_mapper.dart';
import 'package:daostream/data/mappers/work_mapper.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/genre.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

bool _isSqliteAvailable() {
  try {
    final probe = SqliteFtsLocalEventStore.inMemory();
    probe.dispose();
    return true;
  } catch (_) {
    return false;
  }
}

void main() {
  final sqliteAvailable = _isSqliteAvailable();
  final nostr = Nostr.instance;
  final creatorKeys = nostr.services.keys.generateKeyPair();
  final otherKeys = nostr.services.keys.generateKeyPair();
  final creatorSigner = LocalNostrSigner(creatorKeys);
  final otherSigner = LocalNostrSigner(otherKeys);
  final creatorPk = creatorKeys.public.toLowerCase();
  final otherPk = otherKeys.public.toLowerCase();

  final workMapper = WorkMapper();
  final chapterMapper = ChapterMapper();
  final reviewMapper = ReviewMapper();
  final commentMapper = ChapterCommentMapper();
  final readingListMapper = ReadingListMapper();
  final moderationMapper = ModerationMapper();

  group(
    'SqliteFtsLocalEventStore',
    skip: sqliteAvailable
        ? false
        : 'Native sqlite3 dynamic library not available in this test runner.',
    () {
      test(
        'supports FTS5 diacritic-insensitive search, BM25 title priority, safe query sanitization, and structured filters',
        () async {
          final store = SqliteFtsLocalEventStore.inMemory();
          addTearDown(store.dispose);

          final workTitleMatch = WorkEntity(
            id: 'dragao-celestial',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.daoStreamWork,
              pubkey: creatorPk,
              identifier: 'dragao-celestial',
            ),
            creatorPubKey: creatorPk,
            title: 'Dragão Celestial',
            altTitles: const [AltTitle(title: 'Tianlong Shen')],
            workType: WorkType.manhua,
            status: WorkStatus.ongoing,
            summary: 'Um cultivador desperta em um reino antigo.',
            genres: const [GenreEntity(id: 'action', name: 'Ação')],
            externalIds: const [ExternalId(provider: 'anilist', value: '998877')],
            updatedAt: DateTime.utc(2026, 12, 1),
          );

          final workBodyMatch = WorkEntity(
            id: 'espada-sombria',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.daoStreamWork,
              pubkey: creatorPk,
              identifier: 'espada-sombria',
            ),
            creatorPubKey: creatorPk,
            title: 'Espada Sombria',
            workType: WorkType.manhwa,
            status: WorkStatus.completed,
            summary: 'Na lendária batalha contra o dragao dourado do norte.',
            genres: const [GenreEntity(id: 'fantasy', name: 'Fantasia')],
            updatedAt: DateTime.utc(2026, 12, 6),
          );

          final nsfwWork = WorkEntity(
            id: 'dragao-proibido',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.daoStreamWork,
              pubkey: creatorPk,
              identifier: 'dragao-proibido',
            ),
            creatorPubKey: creatorPk,
            title: 'Dragão Proibido',
            workType: WorkType.manga,
            contentRating: ContentRating.nsfw,
            summary: 'Conteúdo adulto +18.',
            updatedAt: DateTime.utc(2026, 12, 6),
          );

          for (final w in [workTitleMatch, workBodyMatch, nsfwWork]) {
            final ev = await creatorSigner.signEvent(
              kind: NostrKinds.daoStreamWork,
              content: w.summary,
              tags: workMapper.toTags(w),
              createdAt: w.updatedAt,
            );
            expect(store.upsertEvent(ev), isTrue);
          }

          // Diacritic-insensitive + BM25 title match ranks above body match + NSFW excluded by default
          final searchDragao = store.searchWorks(query: 'dragao');
          expect(searchDragao.map((w) => w.id).toList(), [
            'dragao-celestial',
            'espada-sombria',
          ]);

          // Include NSFW
          final searchWithNsfw = store.searchWorks(
            query: 'dragao',
            includeNsfw: true,
          );
          expect(searchWithNsfw.length, 3);

          // Structured filters combined with FTS5
          final manhwaOnly = store.searchWorks(
            query: 'dragao',
            workType: WorkType.manhwa,
            genreSlug: 'fantasy',
            status: WorkStatus.completed,
          );
          expect(manhwaOnly.map((w) => w.id).toList(), ['espada-sombria']);

          // External ID lookup via FTS5
          final byExternalId = store.searchWorks(query: 'anilist:998877');
          expect(byExternalId.map((w) => w.id).toList(), ['dragao-celestial']);

          // Malformed FTS5 operator input must not throw
          expect(
            () => store.searchWorks(query: '"dragao"* OR (NOT -test:^1)'),
            returnsNormally,
          );
        },
      );

      test(
        'enforces NIP-01 addressable replacement and NIP-09 author-verified deletion across FTS5 index',
        () async {
          final store = SqliteFtsLocalEventStore.inMemory();
          addTearDown(store.dispose);

          final coord = AddressableCoordinate(
            kind: NostrKinds.daoStreamWork,
            pubkey: creatorPk,
            identifier: 'solo-chronicles',
          );

          final v1Work = WorkEntity(
            id: 'solo-chronicles',
            coordinate: coord,
            creatorPubKey: creatorPk,
            title: 'Título Antigo Alpha',
            summary: 'Primeira versão da sinopse.',
            updatedAt: DateTime.utc(2026, 12, 1),
          );
          final v2Work = WorkEntity(
            id: 'solo-chronicles',
            coordinate: coord,
            creatorPubKey: creatorPk,
            title: 'Título Novo Omega',
            summary: 'Segunda versão atualizada.',
            updatedAt: DateTime.utc(2026, 12, 5),
          );

          final evV1 = await creatorSigner.signEvent(
            kind: NostrKinds.daoStreamWork,
            content: v1Work.summary,
            tags: workMapper.toTags(v1Work),
            createdAt: v1Work.updatedAt,
          );
          final evV2 = await creatorSigner.signEvent(
            kind: NostrKinds.daoStreamWork,
            content: v2Work.summary,
            tags: workMapper.toTags(v2Work),
            createdAt: v2Work.updatedAt,
          );

          expect(store.upsertEvent(evV1), isTrue);
          expect(store.upsertEvent(evV2), isTrue);
          // Re-inserir versão mais antiga deve ser ignorado (NIP-01)
          expect(store.upsertEvent(evV1), isFalse);

          expect(store.getWork(coord)?.title, 'Título Novo Omega');
          expect(store.searchWorks(query: 'Alpha'), isEmpty);
          expect(store.searchWorks(query: 'Omega').length, 1);

          // Deleção forjada por terceiro deve ser rejeitada (NIP-09)
          final forgedDel = await otherSigner.signEvent(
            kind: NostrKinds.eventDeletion,
            content: 'forged',
            tags: moderationMapper.buildDeletionTags(
              eventIds: [evV2.id!],
              coordinates: [coord],
            ),
            createdAt: DateTime.utc(2026, 12, 6),
          );
          store.upsertEvent(forgedDel);
          expect(store.getWork(coord), isNotNull);

          // Deleção legítima pelo autor remove da tabela principal e do FTS5
          final validDel = await creatorSigner.signEvent(
            kind: NostrKinds.eventDeletion,
            content: 'deleted by author',
            tags: moderationMapper.buildDeletionTags(
              eventIds: [evV2.id!],
              coordinates: [coord],
            ),
            createdAt: DateTime.utc(2026, 12, 6),
          );
          store.upsertEvent(validDel);
          expect(store.getWork(coord), isNull);
          expect(store.searchWorks(query: 'Omega'), isEmpty);
          // Re-inserção após deleção é bloqueada
          expect(store.upsertEvent(evV2), isFalse);
        },
      );

      test(
        'indexes chapters (decimal order), reviews rating summary, comments, reading lists, and cursors',
        () async {
          final store = SqliteFtsLocalEventStore.inMemory();
          addTearDown(store.dispose);

          final workCoord = AddressableCoordinate(
            kind: NostrKinds.daoStreamWork,
            pubkey: creatorPk,
            identifier: 'orv',
          );

          for (final (numRaw, numVal) in const [
            ('2', 2.0),
            ('1.5', 1.5),
            ('1', 1.0),
          ]) {
            final ch = ChapterEntity(
              id: 'orv:v0:c$numRaw:pt-BR',
              coordinate: AddressableCoordinate(
                kind: NostrKinds.daoStreamChapter,
                pubkey: creatorPk,
                identifier: 'orv:v0:c$numRaw:pt-BR',
              ),
              workCoordinate: workCoord,
              publisherPubKey: creatorPk,
              chapterNumberRaw: numRaw,
              chapterNumber: numVal,
              title: 'Cap $numRaw',
              language: 'pt-BR',
              sourceType: ChapterSourceType.creatorOriginal,
              pages: const [MediaAsset(url: 'https://cdn.example.com/1.webp')],
              publishedAt: DateTime.utc(2026, 12, 1),
            );
            final ev = await creatorSigner.signEvent(
              kind: NostrKinds.daoStreamChapter,
              content: '',
              tags: chapterMapper.toTags(ch),
              createdAt: ch.publishedAt,
            );
            expect(store.upsertEvent(ev), isTrue);
          }

          final chapters = store.getChaptersForWork(workCoord, language: 'pt-BR');
          expect(chapters.map((c) => c.chapterNumberRaw).toList(), [
            '1',
            '1.5',
            '2',
          ]);

          // Reviews (2 autores -> média)
          final rev1 = ReviewEntity(
            id: 'r1',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.daoStreamReview,
              pubkey: creatorPk,
              identifier: 'orv',
            ),
            workCoordinate: workCoord,
            authorPubKey: creatorPk,
            rating: 9.0,
            content: 'Excelente!',
            createdAt: DateTime.utc(2026, 12, 2),
          );
          final rev2 = ReviewEntity(
            id: 'r2',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.daoStreamReview,
              pubkey: otherPk,
              identifier: 'orv',
            ),
            workCoordinate: workCoord,
            authorPubKey: otherPk,
            rating: 7.0,
            content: 'Muito bom.',
            createdAt: DateTime.utc(2026, 12, 3),
          );
          store.upsertEvent(
            await creatorSigner.signEvent(
              kind: NostrKinds.daoStreamReview,
              content: rev1.content,
              tags: reviewMapper.toTags(rev1),
              createdAt: rev1.createdAt,
            ),
          );
          store.upsertEvent(
            await otherSigner.signEvent(
              kind: NostrKinds.daoStreamReview,
              content: rev2.content,
              tags: reviewMapper.toTags(rev2),
              createdAt: rev2.createdAt,
            ),
          );

          final summary = store.getWorkRatingSummary(workCoord);
          expect(summary.count, 2);
          expect(summary.average, closeTo(8.0, 0.01));

          // Comentário NIP-22
          final commentEv = await otherSigner.signEvent(
            kind: NostrKinds.comment,
            content: 'Ótimo capítulo!',
            tags: commentMapper.toTags(rootAddress: workCoord),
            createdAt: DateTime.utc(2026, 12, 4),
          );
          expect(store.upsertEvent(commentEv), isTrue);
          expect(store.getCommentsForAddress(workCoord).length, 1);

          // Lista de leitura NIP-51
          final listEntity = ReadingListEntity(
            id: 'reading',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.bookmarkSet,
              pubkey: creatorPk,
              identifier: ReadingListCategory.reading.reservedDTag,
            ),
            ownerPubKey: creatorPk,
            dTag: ReadingListCategory.reading.reservedDTag,
            category: ReadingListCategory.reading,
            title: 'Lendo agora',
            workCoordinates: [workCoord],
            updatedAt: DateTime.utc(2026, 12, 5),
          );
          store.upsertEvent(
            await creatorSigner.signEvent(
              kind: NostrKinds.bookmarkSet,
              content: '',
              tags: readingListMapper.toTags(listEntity),
              createdAt: listEntity.updatedAt,
            ),
          );
          expect(store.getReadingLists(creatorPk).length, 1);

          // Cursores
          final ts = DateTime.utc(2026, 12, 6, 15, 0);
          store.setLastSeen('catalog', ts);
          expect(store.getLastSeen('catalog'), ts);
        },
      );

      test(
        'migrates legacy JSON snapshot on hydrate() and persists data across SQLite restarts',
        () async {
          final tempDir = await Directory.systemTemp.createTemp('daostream_sqlite_test_');
          addTearDown(() async {
            if (await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });

          // 1. Prepara snapshot legado em JSON via IndexedLocalEventStore
          final legacyStore = IndexedLocalEventStore();
          final work = WorkEntity(
            id: 'legacy-manhua',
            coordinate: AddressableCoordinate(
              kind: NostrKinds.daoStreamWork,
              pubkey: creatorPk,
              identifier: 'legacy-manhua',
            ),
            creatorPubKey: creatorPk,
            title: 'Crônicas do Imortal',
            summary: 'Obra migrada automaticamente do snapshot JSON legado.',
            updatedAt: DateTime.utc(2026, 12, 6),
          );
          final ev = await creatorSigner.signEvent(
            kind: NostrKinds.daoStreamWork,
            content: work.summary,
            tags: workMapper.toTags(work),
            createdAt: work.updatedAt,
          );
          legacyStore.upsertEvent(ev);

          final legacyPersistence = FileCachePersistence(
            directory: tempDir,
            fileName: 'daostream_events_v1.json',
          );
          await legacyPersistence.writeSnapshot(legacyStore.exportSnapshotJson());

          final dbPath =
              '${tempDir.path}${Platform.pathSeparator}daostream_events_v1.sqlite';

          // 2. Primeira abertura migra do JSON automaticamente
          final store1 = SqliteFtsLocalEventStore.file(
            dbPath,
            legacyJsonPersistence: legacyPersistence,
          );
          final migrated = await store1.hydrate();
          expect(migrated, 1);
          expect(
            store1.searchWorks(query: 'cronicas').map((w) => w.id).toList(),
            ['legacy-manhua'],
          );
          expect(await store1.persistedSizeBytes(), greaterThan(0));
          await store1.flushNow();
          store1.dispose();

          // 3. Segunda abertura sem JSON legado ainda mantém todos os dados + FTS5
          final store2 = SqliteFtsLocalEventStore.file(dbPath);
          addTearDown(store2.dispose);
          expect(
            store2.searchWorks(query: 'imortal').map((w) => w.id).toList(),
            ['legacy-manhua'],
          );
        },
      );
    },
  );
}

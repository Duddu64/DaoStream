import 'dart:convert';

import 'package:daostream/core/nostr/imeta_parser.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/mappers/chapter_comment_mapper.dart';
import 'package:daostream/data/mappers/chapter_mapper.dart';
import 'package:daostream/data/mappers/moderation_mapper.dart';
import 'package:daostream/data/mappers/profile_mapper.dart';
import 'package:daostream/data/mappers/reading_list_mapper.dart';
import 'package:daostream/data/mappers/relay_list_mapper.dart';
import 'package:daostream/data/mappers/review_mapper.dart';
import 'package:daostream/data/mappers/work_mapper.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/genre_taxonomy.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late NostrKeyPairs keyPair;
  const sha256Sample =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  setUp(() {
    keyPair = NostrKeyPairs.generate();
  });

  group('GenreTaxonomy & ImetaParser', () {
    test('normalizes localized aliases to canonical slugs', () {
      expect(GenreTaxonomy.normalizeCanonicalSlug('Ação'), 'action');
      expect(GenreTaxonomy.normalizeCanonicalSlug('Xianxia'), 'cultivation');
      expect(GenreTaxonomy.normalizeCanonicalSlug('Artes Marciais'), 'martial-arts');
      expect(GenreTaxonomy.normalizeCanonicalSlug('tag-livre-qualquer'), isNull);
    });

    test('round-trips imeta tag and filters unsafe fallback URLs', () {
      const asset = MediaAsset(
        url: 'https://blossom.example.com/page1.webp',
        mimeType: 'image/webp',
        sha256: sha256Sample,
        width: 800,
        height: 2400,
        blurhash: 'LKO2?U%2Tw=w',
        fallbackUrls: [
          'https://cdn2.example.com/page1.webp',
          'http://insecure.example.com/page1.webp',
        ],
      );

      final tag = ImetaParser.toTag(asset);
      final parsed = ImetaParser.tryParseTag(tag);

      expect(parsed, isNotNull);
      expect(parsed!.url, asset.url);
      expect(parsed.mimeType, 'image/webp');
      expect(parsed.sha256, sha256Sample);
      expect(parsed.width, 800);
      expect(parsed.height, 2400);
      expect(parsed.blurhash, 'LKO2?U%2Tw=w');
      expect(parsed.fallbackUrls, ['https://cdn2.example.com/page1.webp']);
    });
  });

  group('Domain Mappers round-trips', () {
    test('WorkMapper serializes and parses kind 35001 with taxonomy and NIP-73', () {
      final mapper = WorkMapper();
      final coord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: keyPair.public.toLowerCase(),
        identifier: 'solo-leveling',
      );
      final work = WorkEntity(
        id: 'solo-leveling',
        coordinate: coord,
        creatorPubKey: keyPair.public.toLowerCase(),
        title: 'Solo Leveling',
        altTitles: const [AltTitle(title: '나 혼자만 레벨업', language: 'ko')],
        workType: WorkType.manhwa,
        readingDirection: ReadingDirection.vertical,
        status: WorkStatus.completed,
        originalLanguage: 'ko',
        releaseYear: 2018,
        authors: const [CreatorCredit(name: 'Chugong')],
        artists: const [CreatorCredit(name: 'DUBU')],
        summary: 'Caçadores enfrentam portais.',
        cover: const MediaAsset(
          url: 'https://blossom.example.com/cover.webp',
          sha256: sha256Sample,
          width: 800,
          height: 1200,
        ),
        genres: [
          GenreTaxonomy.toCanonicalGenre('action')!,
          GenreTaxonomy.toCanonicalGenre('fantasy')!,
        ],
        freeTags: const ['dungeon'],
        externalIds: const [ExternalId(provider: 'anilist', value: '105398')],
        officialLinks: const ['https://tapas.io/series/solo-leveling'],
        updatedAt: DateTime.utc(2026, 12, 1),
      );

      final tags = mapper.toTags(work);
      expect(tags.any((t) => t[0] == 'alt'), isTrue);

      final event = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: work.summary,
        keyPairs: keyPair,
        tags: tags,
      );

      final parsed = mapper.tryFromNostrEvent(event);
      expect(parsed, isNotNull);
      expect(parsed!.title, 'Solo Leveling');
      expect(parsed.workType, WorkType.manhwa);
      expect(parsed.status, WorkStatus.completed);
      expect(parsed.altTitles.first.title, '나 혼자만 레벨업');
      expect(parsed.genres.map((g) => g.id).toList(), ['action', 'fantasy']);
      expect(parsed.freeTags, ['dungeon']);
      expect(parsed.externalIds.first.toTagValue(), 'anilist:105398');
      expect(parsed.cover?.sha256, sha256Sample);
    });

    test('ChapterMapper round-trips decimal chapters and imeta pages', () {
      final mapper = ChapterMapper();
      final workCoord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: keyPair.public.toLowerCase(),
        identifier: 'solo-leveling',
      );
      final chapter = ChapterEntity(
        id: 'solo-leveling:v1:c10.5:pt-BR',
        coordinate: AddressableCoordinate(
          kind: NostrKinds.daoStreamChapter,
          pubkey: keyPair.public.toLowerCase(),
          identifier: 'solo-leveling:v1:c10.5:pt-BR',
        ),
        workCoordinate: workCoord,
        publisherPubKey: keyPair.public.toLowerCase(),
        volume: '1',
        chapterNumberRaw: '10.5',
        chapterNumber: 10.5,
        title: 'Capítulo Extra',
        language: 'pt-BR',
        sourceType: ChapterSourceType.creatorOriginal,
        groupName: 'Estúdio Indie',
        pages: const [
          MediaAsset(url: 'https://blossom.example.com/p1.webp', width: 800, height: 2400),
          MediaAsset(url: 'https://blossom.example.com/p2.webp', width: 800, height: 2400),
        ],
        publishedAt: DateTime.utc(2026, 12, 1),
      );

      final event = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamChapter,
        content: 'Notas do autor',
        keyPairs: keyPair,
        tags: mapper.toTags(chapter),
      );

      final parsed = mapper.tryFromNostrEvent(event);
      expect(parsed, isNotNull);
      expect(parsed!.chapterNumber, 10.5);
      expect(parsed.pages.length, 2);
      expect(parsed.workCoordinate, workCoord);
      expect(parsed.groupName, 'Estúdio Indie');
    });

    test('ReviewMapper, ReadingListMapper, ChapterCommentMapper, ProfileMapper, RelayListMapper & ReadingProgress', () {
      final workCoord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: keyPair.public.toLowerCase(),
        identifier: 'omniscient-reader',
      );

      // Review
      final reviewMapper = ReviewMapper();
      final review = ReviewEntity(
        id: '',
        coordinate: AddressableCoordinate(
          kind: NostrKinds.daoStreamReview,
          pubkey: keyPair.public.toLowerCase(),
          identifier: 'review:${workCoord.toTagValue()}',
        ),
        workCoordinate: workCoord,
        authorPubKey: keyPair.public.toLowerCase(),
        rating: 9.5,
        verdict: ReviewVerdict.recommended,
        content: 'Obra-prima.',
        spoilerWarning: 'Spoiler arco final',
        createdAt: DateTime.utc(2026, 12, 1),
      );
      final reviewEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamReview,
        content: review.content,
        keyPairs: keyPair,
        tags: reviewMapper.toTags(review),
      );
      final parsedReview = reviewMapper.tryFromNostrEvent(reviewEvent);
      expect(parsedReview?.rating, 9.5);
      expect(parsedReview?.verdict, ReviewVerdict.recommended);
      expect(parsedReview?.hasSpoilerWarning, isTrue);

      // ReadingList NIP-51 (30003)
      final listMapper = ReadingListMapper();
      final list = ReadingListEntity(
        id: '',
        coordinate: AddressableCoordinate(
          kind: NostrKinds.bookmarkSet,
          pubkey: keyPair.public.toLowerCase(),
          identifier: ReadingListCategory.reading.reservedDTag,
        ),
        ownerPubKey: keyPair.public.toLowerCase(),
        dTag: ReadingListCategory.reading.reservedDTag,
        category: ReadingListCategory.reading,
        title: 'Lendo agora',
        workCoordinates: [workCoord],
        updatedAt: DateTime.utc(2026, 12, 1),
      );
      final listEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.bookmarkSet,
        content: '',
        keyPairs: keyPair,
        tags: listMapper.toTags(list),
      );
      final parsedList = listMapper.tryFromNostrEvent(listEvent);
      expect(parsedList?.category, ReadingListCategory.reading);
      expect(parsedList?.containsWork(workCoord), isTrue);

      // ChapterComment NIP-22 (1111)
      final commentMapper = ChapterCommentMapper();
      final commentEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.comment,
        content: 'Que plot twist!',
        keyPairs: keyPair,
        tags: commentMapper.toTags(
          rootAddress: workCoord,
          spoilerWarning: 'spoiler: cap 50',
        ),
      );
      final parsedComment = commentMapper.tryFromNostrEvent(commentEvent);
      expect(parsedComment?.rootAddress, workCoord);
      expect(parsedComment?.spoilerWarning, 'spoiler: cap 50');

      // Profile NIP-01/24 (0)
      final profileEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.metadata,
        content: jsonEncode({
          'name': 'leitor',
          'display_name': 'Leitor DaoStream',
          'nip05': 'leitor@daostream.app',
          'picture': 'https://cdn.example.com/avatar.png',
          'website': 'javascript:alert(1)',
        }),
        keyPairs: keyPair,
      );
      final profile = ProfileMapper().tryFromNostrEvent(profileEvent);
      expect(profile?.preferredName, 'Leitor DaoStream');
      expect(profile?.pictureUrl, 'https://cdn.example.com/avatar.png');
      expect(profile?.website, isNull);

      // RelayList NIP-65 (10002)
      final relayMapper = RelayListMapper();
      final relayEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.relayList,
        content: '',
        keyPairs: keyPair,
        tags: relayMapper.toTags(const [
          RelayEntity(url: 'wss://relay.damus.io', isReadEnabled: true, isWriteEnabled: true),
          RelayEntity(url: 'wss://nos.lol', isReadEnabled: false, isWriteEnabled: true),
          RelayEntity(url: 'ws://insecure.relay', isReadEnabled: true, isWriteEnabled: true),
        ]),
      );
      final relayList = relayMapper.tryFromNostrEvent(relayEvent);
      expect(relayList?.readRelays, ['wss://relay.damus.io']);
      expect(relayList?.writeRelays, ['wss://relay.damus.io', 'wss://nos.lol']);

      // MuteList NIP-51 (10000)
      final modMapper = ModerationMapper();
      final muteEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.muteList,
        content: '',
        keyPairs: keyPair,
        tags: modMapper.buildMuteListTags(
          MuteListEntity(
            ownerPubKey: keyPair.public.toLowerCase(),
            mutedHashtags: const {'spam'},
            mutedWords: const {'cassino'},
            updatedAt: DateTime.utc(2026, 12, 1),
          ),
        ),
      );
      final muteList = modMapper.tryParseMuteList(muteEvent);
      expect(muteList?.matchesContentOrTags('Venha jogar cassino', const []), isTrue);
      expect(muteList?.matchesContentOrTags('Capítulo novo', const ['manhua']), isFalse);

      // ReadingProgress JSON payload
      final progress = ReadingProgressEntity(
        workCoordinate: workCoord,
        lastChapterNumber: '12.5',
        currentPage: 18,
        scrollRatio: 0.75,
        readChapters: const {'1', '2', '12.5'},
        updatedAt: DateTime.utc(2026, 12, 1, 15, 0),
      );
      final restoredProgress = ReadingProgressEntity.tryFromPayloadJson(
        progress.toPayloadJson(),
      );
      expect(restoredProgress?.currentPage, 18);
      expect(restoredProgress?.readChapters.contains('12.5'), isTrue);
    });
  });
}

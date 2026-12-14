import 'dart:convert';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/services/chapter_page_resolver.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const bool _runLiveTests = bool.fromEnvironment('RUN_LIVE_TESTS');
const _pk = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _mdChapterUuid = '11111111-2222-3333-4444-555555555555';

void main() {
  test(
    'MangaDexChapterPageResolver retries HTTP 429/503 with backoff and succeeds',
    () async {
      var attempts = 0;
      final mockClient = MockClient((request) async {
        attempts++;
        if (attempts == 1) {
          return http.Response('rate limited', 429);
        }
        if (attempts == 2) {
          return http.Response('unavailable', 503);
        }
        return http.Response(
          jsonEncode({
            'baseUrl': 'https://uploads.mangadex.org',
            'chapter': {
              'hash': 'hash123',
              'data': ['01.jpg'],
              'dataSaver': ['01-s.jpg'],
            },
          }),
          200,
        );
      });

      final resolver = MangaDexChapterPageResolver(
        client: mockClient,
        baseRetryDelay: Duration.zero,
      );

      final work = WorkEntity(
        id: 'test-work',
        coordinate: const AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: _pk,
          identifier: 'test-work',
        ),
        creatorPubKey: _pk,
        title: 'Test Work',
        updatedAt: DateTime.utc(2026, 12, 13),
      );
      final chapter = ChapterEntity(
        id: 'cap-1',
        coordinate: const AddressableCoordinate(
          kind: NostrKinds.daoStreamChapter,
          pubkey: _pk,
          identifier: 'cap-1',
        ),
        workCoordinate: work.coordinate,
        publisherPubKey: _pk,
        chapterNumberRaw: '1',
        chapterNumber: 1,
        title: 'Cap 1',
        sourceType: ChapterSourceType.officialLink,
        externalIds: const [
          ExternalId(provider: 'mangadex', value: _mdChapterUuid),
        ],
        publishedAt: DateTime.utc(2026, 12, 13),
      );

      final resolved = await resolver.resolve(work: work, chapter: chapter);
      expect(attempts, 3);
      expect(resolved.hasPages, isTrue);
      expect(
        resolved.pages.first.url,
        'https://uploads.mangadex.org/data/hash123/01.jpg',
      );
    },
  );

  test(
    'LIVE OPT-IN: MangaDexChapterPageResolver fetches real hosted pages from api.mangadex.org',
    () async {
      final client = http.Client();
      addTearDown(client.close);

      // Busca 1 capítulo hospedado real (sem externalUrl) no MangaDex.
      final feedRes = await client.get(
        Uri.parse(
          'https://api.mangadex.org/chapter?limit=5&includeExternalUrl=0&translatedLanguage[]=en&order[readableAt]=desc',
        ),
        headers: const {'User-Agent': 'DaoStream/LiveTest'},
      );
      expect(feedRes.statusCode, 200);

      final data = (jsonDecode(feedRes.body)['data'] as List)
          .cast<Map<String, dynamic>>();
      final hosted = data.firstWhere((item) {
        final attrs = item['attributes'] as Map<String, dynamic>;
        final pages = (attrs['pages'] as num?)?.toInt() ?? 0;
        final ext = attrs['externalUrl'];
        return pages > 0 && (ext == null || (ext is String && ext.isEmpty));
      });

      final chapterId = hosted['id'] as String;
      final resolver = MangaDexChapterPageResolver(client: client);
      final work = WorkEntity(
        id: 'live-work',
        coordinate: const AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: _pk,
          identifier: 'live-work',
        ),
        creatorPubKey: _pk,
        title: 'Live Test',
        updatedAt: DateTime.now().toUtc(),
      );
      final chapter = ChapterEntity(
        id: 'live-cap',
        coordinate: const AddressableCoordinate(
          kind: NostrKinds.daoStreamChapter,
          pubkey: _pk,
          identifier: 'live-cap',
        ),
        workCoordinate: work.coordinate,
        publisherPubKey: _pk,
        chapterNumberRaw: '1',
        chapterNumber: 1,
        title: 'Live Cap',
        sourceType: ChapterSourceType.officialLink,
        externalIds: [ExternalId(provider: 'mangadex', value: chapterId)],
        publishedAt: DateTime.now().toUtc(),
      );

      final result = await resolver.resolve(
        work: work,
        chapter: chapter,
        dataSaver: true,
      );
      expect(result.hasPages, isTrue);
      expect(result.pages.first.url, startsWith('https://'));
    },
    skip: _runLiveTests
        ? false
        : 'Teste live opt-in (rode com --dart-define=RUN_LIVE_TESTS=true)',
  );
}

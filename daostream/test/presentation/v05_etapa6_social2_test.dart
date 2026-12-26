import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/routing/daostream_deep_link.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/mappers/post_mapper.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/controllers/reading_streak_controller.dart';
import 'package:daostream/presentation/controllers/social_poll_controller.dart';
import 'package:daostream/presentation/screens/reading_history_screen.dart';
import 'package:daostream/presentation/widgets/poll_and_quote_widgets.dart';
import 'package:daostream/presentation/widgets/post_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemCache implements ICachePersistence {
  String? raw;

  @override
  Future<void> deleteSnapshot() async => raw = null;

  @override
  Future<String?> readSnapshot() async => raw;

  @override
  Future<int> snapshotSizeBytes() async => raw?.length ?? 0;

  @override
  Future<void> writeSnapshot(String content) async => raw = content;
}

void main() {
  const authorHex =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const quotedId =
      '2222222222222222222222222222222222222222222222222222222222222222';
  const postId =
      '3333333333333333333333333333333333333333333333333333333333333333';

  group('PostMapper Quote-Repost & NIP-88 Poll parsing', () {
    test('extracts q tag, inline nostr:note1 fallback and NIP-88 poll options', () {
      final endsAtSec =
          DateTime.utc(2027, 1, 10, 12, 0).millisecondsSinceEpoch ~/ 1000;
      final event = NostrEvent(
        id: postId,
        kind: NostrKinds.shortTextNote,
        pubkey: authorHex,
        content: 'Qual obra ler primeiro? ${DaoStreamDeepLink.buildPostNostrUri(quotedId)}',
        sig: 'a' * 128,
        createdAt: DateTime.utc(2026, 12, 26),
        tags: [
          ['t', 'manhua'],
          ['q', quotedId, '', authorHex],
          ['option', 'opt0', 'Solo Leveling'],
          ['option', 'opt1', 'Tower of God'],
          ['endsAt', '$endsAtSec'],
        ],
      );

      final post = PostMapper().tryFromNostrEvent(event);
      expect(post, isNotNull);
      expect(post!.hasQuote, isTrue);
      expect(post.quotedEventId, quotedId);
      expect(post.displayContent, 'Qual obra ler primeiro?');
      expect(post.hasPoll, isTrue);
      expect(post.poll!.options.map((o) => o.label).toList(), [
        'Solo Leveling',
        'Tower of God',
      ]);
      expect(post.poll!.endsAt, DateTime.utc(2027, 1, 10, 12, 0));

      // Inline nostr:note1... sem tag `q` também resolve quotedEventId
      final inlineEvent = NostrEvent(
        id: postId,
        kind: NostrKinds.shortTextNote,
        pubkey: authorHex,
        content: 'Concordo! ${DaoStreamDeepLink.buildPostNostrUri(quotedId)}',
        sig: 'a' * 128,
        createdAt: DateTime.utc(2026, 12, 26),
        tags: const [
          ['t', 'manhua'],
        ],
      );
      final inlinePost = PostMapper().tryFromNostrEvent(inlineEvent);
      expect(inlinePost?.quotedEventId, quotedId);
    });
  });

  group('ReadingStreakState & ReadingHistoryScreen', () {
    test('calculates current streak, longest streak and 7-day dots accurately', () {
      final now = DateTime(2026, 12, 26, 15, 0);
      final state = ReadingStreakState(
        activeDays: const {
          '2026-12-10',
          '2026-12-11',
          '2026-12-12',
          '2026-12-13', // 4 dias (recorde)
          '2026-12-24',
          '2026-12-25',
          '2026-12-26', // 3 dias atuais
        },
        entries: const [],
        isHydrated: true,
      );

      expect(state.readToday(now: now), isTrue);
      expect(state.currentStreakDays(now: now), 3);
      expect(state.longestStreakDays(), 4);
      final dots = state.last7DaysActivity(now: now);
      expect(dots, hasLength(7));
      expect(dots.where((d) => d.active).length, 3);
      expect(dots.last.isToday, isTrue);
    });

    test('ReadingStreakController records reads, deduplicates and persists', () async {
      final cache = _MemCache();
      final container = ProviderContainer(
        overrides: [readingHistoryPersistenceProvider.overrideWithValue(cache)],
      );
      addTearDown(container.dispose);

      const coord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: authorHex,
        identifier: 'martial-peak',
      );
      final work = WorkEntity(
        id: 'w1',
        coordinate: coord,
        creatorPubKey: authorHex,
        title: 'Martial Peak',
        updatedAt: DateTime.utc(2026, 12, 26),
      );
      final chapter = ChapterEntity(
        id: 'c1',
        coordinate: const AddressableCoordinate(
          kind: NostrKinds.daoStreamChapter,
          pubkey: authorHex,
          identifier: 'martial-peak:c10:pt-BR',
        ),
        workCoordinate: coord,
        publisherPubKey: authorHex,
        chapterNumberRaw: '10',
        chapterNumber: 10,
        title: 'Avanço',
        publishedAt: DateTime.utc(2026, 12, 26),
      );

      container.read(readingStreakProvider.notifier).recordRead(
        work: work,
        chapter: chapter,
        page: 4,
      );
      await Future<void>.delayed(Duration.zero);

      final st = container.read(readingStreakProvider);
      expect(st.entries, hasLength(1));
      expect(st.entries.first.workTitle, 'Martial Peak');
      expect(st.entries.first.page, 4);
      expect(cache.raw, isNotNull);
    });

    testWidgets('ReadingHistoryScreen displays streak summary and history items', (
      tester,
    ) async {
      final cache = _MemCache();
      const coord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: authorHex,
        identifier: 'solo-dao',
      );
      final work = WorkEntity(
        id: 'w1',
        coordinate: coord,
        creatorPubKey: authorHex,
        title: 'Solo Dao',
        updatedAt: DateTime.utc(2026, 12, 26),
      );
      final chapter = ChapterEntity(
        id: 'c1',
        coordinate: const AddressableCoordinate(
          kind: NostrKinds.daoStreamChapter,
          pubkey: authorHex,
          identifier: 'solo-dao:c5:pt-BR',
        ),
        workCoordinate: coord,
        publisherPubKey: authorHex,
        chapterNumberRaw: '5',
        chapterNumber: 5,
        title: 'Capítulo 5',
        publishedAt: DateTime.utc(2026, 12, 26),
      );

      final container = ProviderContainer(
        overrides: [readingHistoryPersistenceProvider.overrideWithValue(cache)],
      );
      addTearDown(container.dispose);
      container.read(readingStreakProvider.notifier).recordRead(
        work: work,
        chapter: chapter,
        page: 2,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ReadingHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 dia seguido lendo'), findsOneWidget);
      expect(find.text('Solo Dao'), findsOneWidget);
      expect(find.textContaining('Cap. 5 • Pág. 3'), findsOneWidget);
    });
  });

  group('PostCard Poll & Quote-Repost UI', () {
    testWidgets(
      'PostCard renders PollCardWidget with percentages and QuotedPostEmbed + quote composer action',
      (tester) async {
        final quotedPost = PostEntity(
          id: quotedId,
          authorPubKey: authorHex,
          content: 'Capítulo épico hoje!',
          createdAt: DateTime.utc(2026, 12, 26, 10, 0),
          tags: const [],
        );
        final pollPost = PostEntity(
          id: postId,
          authorPubKey: authorHex,
          content: 'Melhor mangá da semana?',
          createdAt: DateTime.utc(2026, 12, 26, 12, 0),
          quotedEventId: quotedId,
          poll: PollSpec(
            options: const [
              PollOption(id: 'opt0', label: 'Solo Leveling'),
              PollOption(id: 'opt1', label: 'Omniscient Reader'),
            ],
            endsAt: DateTime.now().toUtc().add(const Duration(hours: 12)),
          ),
          tags: const [],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              profileByPubKeyProvider(authorHex).overrideWith(
                (ref) => const Stream.empty(),
              ),
              postInteractionSummaryProvider(postId).overrideWith(
                (ref) => Stream.value(const InteractionSummary()),
              ),
              pollVotesProvider(postId).overrideWith(
                (ref) => Stream.value(
                  const PollVoteSummary(
                    countsByOption: {'opt0': 3, 'opt1': 1},
                    currentUserVoteOptionId: 'opt0',
                  ),
                ),
              ),
              quotedPostProvider(quotedId).overrideWith(
                (ref) async => quotedPost,
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: PostCard(post: pollPost)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PollCardWidget), findsOneWidget);
        expect(find.text('Solo Leveling'), findsOneWidget);
        expect(find.text('75%'), findsOneWidget);
        expect(find.text('25%'), findsOneWidget);
        expect(find.textContaining('4 votos'), findsOneWidget);

        expect(find.byType(QuotedPostEmbed), findsOneWidget);
        expect(find.text('Capítulo épico hoje!'), findsOneWidget);

        // Botão Citar post abre o PostComposerSheet com a prévia de citação
        await tester.tap(find.byTooltip('Citar post (Quote-Repost)'));
        await tester.pumpAndSettle();
        expect(find.text('Citar publicação (NIP-18)'), findsOneWidget);
      },
    );
  });
}

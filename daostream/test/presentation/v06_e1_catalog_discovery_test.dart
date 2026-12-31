import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/genre.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/catalog_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/screens/catalog_screen.dart';
import 'package:daostream/presentation/utils/catalog_discovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubWorkRepo implements IWorkRepository {
  final List<WorkEntity> works;

  _StubWorkRepo(this.works);

  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) => Stream<WorkEntity>.fromIterable(works);

  @override
  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) => works;

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => const Stream<ChapterEntity>.empty();

  @override
  Stream<ReviewEntity> listenToReviews(AddressableCoordinate workCoordinate) =>
      const Stream<ReviewEntity>.empty();

  @override
  ({double average, int count}) getRatingSummary(
    AddressableCoordinate workCoordinate,
  ) => (average: 0.0, count: 0);

  @override
  Stream<ChapterCommentEntity> listenToComments(
    AddressableCoordinate rootAddress,
  ) => const Stream<ChapterCommentEntity>.empty();

  @override
  Future<WorkEntity> publishWork({
    required WorkEntity work,
    required NostrSigner signer,
  }) async => work;

  @override
  Future<ChapterEntity> publishChapter({
    required ChapterEntity chapter,
    required NostrSigner signer,
  }) async => chapter;

  @override
  Future<ReviewEntity> publishReview({
    required ReviewEntity review,
    required NostrSigner signer,
  }) async => review;

  @override
  Future<ChapterCommentEntity> publishComment({
    required AddressableCoordinate rootAddress,
    required String content,
    required NostrSigner signer,
    String? parentEventId,
    String? parentAuthorPubKey,
    String? spoilerWarning,
  }) async => throw UnimplementedError();
}

class _FixedLibraryController extends LibraryController {
  final LibraryState initial;

  _FixedLibraryController(this.initial);

  @override
  LibraryState build() => initial;
}

void main() {
  const pubkey =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const actionGenre = GenreEntity(id: 'action', name: 'Ação');
  const fantasyGenre = GenreEntity(id: 'fantasy', name: 'Fantasia');
  const romanceGenre = GenreEntity(id: 'romance', name: 'Romance');

  WorkEntity makeWork(
    String slug,
    String title, {
    List<GenreEntity> genres = const [],
    WorkStatus status = WorkStatus.ongoing,
    String? originalLanguage,
    DateTime? updatedAt,
  }) {
    return WorkEntity(
      id: slug,
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: pubkey,
        identifier: slug,
      ),
      creatorPubKey: pubkey,
      title: title,
      genres: genres,
      status: status,
      originalLanguage: originalLanguage,
      updatedAt: updatedAt ?? DateTime.utc(2026, 12, 26),
    );
  }

  group('CatalogDiscoveryEngine', () {
    test(
      'recommends matching genres excluding works already in library',
      () {
        final inLib = makeWork(
          'solo-in-lib',
          'Solo In Library',
          genres: const [actionGenre, fantasyGenre],
        );
        final recBest = makeWork(
          'tower-rec',
          'Tower Match',
          genres: const [actionGenre, fantasyGenre],
        );
        final recPartial = makeWork(
          'partial-rec',
          'Action Only',
          genres: const [actionGenre],
        );
        final unrelated = makeWork(
          'rom-other',
          'Pure Romance',
          genres: const [romanceGenre],
        );

        final library = LibraryState(
          worksByCategory: {
            ReadingListCategory.favorites: [inLib],
          },
          isHydrated: true,
        );

        final result = CatalogDiscoveryEngine.buildRecommendations(
          works: [inLib, unrelated, recPartial, recBest],
          library: library,
          ratingLookup: (_) => (average: 0.0, count: 0),
        );

        expect(result.isNotEmpty, isTrue);
        expect(result.basedOnGenres, containsAll(['Ação', 'Fantasia']));
        expect(result.works.map((w) => w.id).toList(), [
          'tower-rec',
          'partial-rec',
        ]);
      },
    );

    test('sorts works by topRated (Bayesian), trending and titleAZ', () {
      final wA = makeWork('a', 'Zebra Tales', updatedAt: DateTime.utc(2026, 12, 1));
      final wB = makeWork('b', 'Alpha Peak', updatedAt: DateTime.utc(2026, 12, 20));
      final wC = makeWork('c', 'Mid Story', updatedAt: DateTime.utc(2026, 12, 10));

      final ratings = <String, ({double average, int count})>{
        wA.canonicalKey: (average: 9.5, count: 12),
        wB.canonicalKey: (average: 10.0, count: 1),
        wC.canonicalKey: (average: 0.0, count: 0),
      };

      final topRated = CatalogDiscoveryEngine.sortWorks(
        works: [wC, wB, wA],
        order: CatalogSortOrder.topRated,
        ratingLookup: (w) => ratings[w.canonicalKey] ?? (average: 0.0, count: 0),
        chapterCountLookup: (_) => 5,
      );
      // 9.5 com 12 reviews supera 10.0 com apenas 1 review (média bayesiana)
      expect(topRated.first.id, 'a');

      final az = CatalogDiscoveryEngine.sortWorks(
        works: [wA, wC, wB],
        order: CatalogSortOrder.titleAZ,
        ratingLookup: (_) => (average: 0.0, count: 0),
        chapterCountLookup: (_) => 0,
      );
      expect(az.map((w) => w.title).toList(), [
        'Alpha Peak',
        'Mid Story',
        'Zebra Tales',
      ]);
    });

    test('matches PT-BR and EN language filters accurately', () {
      final wPt = makeWork('obra-pt', 'Obra PT', originalLanguage: 'pt-BR');
      final wEn = makeWork('obra-en', 'Work EN', originalLanguage: 'en');

      expect(
        CatalogDiscoveryEngine.matchesLanguageFilter(
          work: wPt,
          languageFilterKey: 'pt-br',
          availableChapterLanguages: const {'pt-BR'},
        ),
        isTrue,
      );
      expect(
        CatalogDiscoveryEngine.matchesLanguageFilter(
          work: wEn,
          languageFilterKey: 'pt-br',
          availableChapterLanguages: const {'en'},
        ),
        isFalse,
      );
      expect(
        CatalogDiscoveryEngine.matchesLanguageFilter(
          work: wEn,
          languageFilterKey: 'en',
          availableChapterLanguages: const {'en'},
        ),
        isTrue,
      );
    });
  });

  group('CatalogScreen 2.0 UI', () {
    testWidgets(
      'displays Recomendados para você, Em Alta, library status badges and advanced filters sheet',
      (tester) async {
        final wReading = makeWork(
          'w-reading',
          'Blade of Dao',
          genres: const [actionGenre, fantasyGenre],
          status: WorkStatus.ongoing,
          originalLanguage: 'pt-BR',
        );
        final wRec = makeWork(
          'w-rec',
          'Spirit Sword',
          genres: const [actionGenre, fantasyGenre],
          status: WorkStatus.completed,
          originalLanguage: 'pt-BR',
        );
        final wOther = makeWork(
          'w-other',
          'Calm Slice',
          genres: const [romanceGenre],
          status: WorkStatus.completed,
          originalLanguage: 'en',
        );

        final libraryState = LibraryState(
          worksByCategory: {
            ReadingListCategory.reading: [wReading],
            ReadingListCategory.favorites: [wReading],
          },
          isHydrated: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              workRepositoryProvider.overrideWithValue(
                _StubWorkRepo([wReading, wRec, wOther]),
              ),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
              libraryControllerProvider.overrideWith(
                () => _FixedLibraryController(libraryState),
              ),
              catalogInitialTimeoutProvider.overrideWithValue(
                const Duration(milliseconds: 30),
              ),
              catalogCoalesceWindowProvider.overrideWithValue(Duration.zero),
            ],
            child: const MaterialApp(home: CatalogScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Recomendados para você'), findsOneWidget);
        expect(find.text('Em Alta na Comunidade'), findsOneWidget);
        expect(find.text('Lendo'), findsWidgets);
        expect(find.byIcon(Icons.favorite_rounded), findsWidgets);

        // Abre Filtros Avançados e ativa "Ocultar obras que já tenho na biblioteca" + status "Concluído"
        await tester.tap(find.byTooltip('Filtros avançados e ordenação'));
        await tester.pumpAndSettle();

        expect(find.text('Filtros avançados & Ordenação'), findsOneWidget);
        await tester.tap(find.text('Concluído'));
        await tester.pumpAndSettle();
        final applyBtn = find.text('Aplicar filtros');
        await tester.ensureVisible(applyBtn);
        await tester.tap(applyBtn);
        await tester.pumpAndSettle();

        // Com filtro ativo, faixas editoriais somem e apenas obras Concluídas aparecem
        expect(find.text('Recomendados para você'), findsNothing);
        expect(find.text('Resultados (2)'), findsOneWidget);
        expect(find.text('Blade of Dao'), findsNothing);
        expect(find.text('Spirit Sword'), findsOneWidget);
      },
    );
  });
}

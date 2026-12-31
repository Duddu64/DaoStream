import 'package:flutter/material.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/work.dart';
import '../controllers/library_controller.dart';
import 'chapter_grouping.dart';

enum CatalogSortOrder {
  recent('Mais recentes'),
  trending('Em alta'),
  topRated('Melhor avaliados'),
  titleAZ('A–Z');

  final String label;
  const CatalogSortOrder(this.label);
}

class WorkLibraryBadge {
  final String? progressText;
  final String? statusLabel;
  final Color? statusColor;
  final bool isFavorite;

  const WorkLibraryBadge({
    this.progressText,
    this.statusLabel,
    this.statusColor,
    this.isFavorite = false,
  });
}

class PersonalizedRecommendations {
  final List<WorkEntity> works;
  final List<String> basedOnGenres;

  const PersonalizedRecommendations({
    this.works = const <WorkEntity>[],
    this.basedOnGenres = const <String>[],
  });

  bool get isNotEmpty => works.isNotEmpty;
}

typedef WorkRatingLookup = ({double average, int count}) Function(
  WorkEntity work,
);
typedef WorkChapterLanguagesLookup = Set<String> Function(WorkEntity work);
typedef WorkChapterCountLookup = int Function(WorkEntity work);

/// Motor local 100% privado de descoberta editorial para o Catálogo 2.0:
/// calcula recomendações pelos gêneros da biblioteca do usuário, ranking
/// "Em Alta", filtros de idioma e badges de status sem enviar dados pessoais.
abstract final class CatalogDiscoveryEngine {
  static WorkLibraryBadge resolveLibraryBadge(
    WorkEntity work,
    LibraryState library,
  ) {
    final progress = library.progressFor(work.coordinate);
    final category = library.categoryOf(work.coordinate);
    final isFav = library.isFavorite(work.coordinate);

    final (String? label, Color? color) = switch (category) {
      ReadingListCategory.reading => ('Lendo', const Color(0xFF0284C7)),
      ReadingListCategory.completed => ('Concluído', const Color(0xFF16A34A)),
      ReadingListCategory.planToRead => ('Na lista', const Color(0xFF7C3AED)),
      ReadingListCategory.onHold => ('Pausado', const Color(0xFFD97706)),
      ReadingListCategory.dropped => ('Abandonado', const Color(0xFF64748B)),
      _ => (null, null),
    };

    return WorkLibraryBadge(
      progressText: progress?.lastChapterNumber != null
          ? 'Cap. ${progress!.lastChapterNumber}'
          : null,
      statusLabel: label,
      statusColor: color,
      isFavorite: isFav,
    );
  }

  static bool isWorkInLibrary(WorkEntity work, LibraryState library) {
    return library.categoryOf(work.coordinate) != null ||
        library.isFavorite(work.coordinate);
  }

  /// Verifica se a obra possui tradução/capítulos no idioma filtrado
  /// (`pt-br` ou `en`) usando capítulos locais em cache e metadados da obra.
  static bool matchesLanguageFilter({
    required WorkEntity work,
    required String languageFilterKey,
    required Set<String> availableChapterLanguages,
  }) {
    final target = normalizeChapterLanguageKey(languageFilterKey);
    if (availableChapterLanguages.isNotEmpty) {
      for (final raw in availableChapterLanguages) {
        final norm = normalizeChapterLanguageKey(raw);
        if (norm == target || norm.startsWith('$target-')) return true;
        if (target == 'pt-br' && norm == 'pt') return true;
        if (target == 'en' && norm.startsWith('en')) return true;
      }
      return false;
    }

    // Fallback quando os capítulos ainda não foram carregados no cache local:
    final orig = work.originalLanguage?.trim().toLowerCase() ?? '';
    final slug = work.coordinate.identifier.toLowerCase();
    final tags = work.freeTags.map((t) => t.toLowerCase()).toSet();
    if (target == 'pt-br') {
      if (orig.startsWith('pt') ||
          slug.endsWith('-pt') ||
          slug.contains('pt-br') ||
          tags.contains('pt-br') ||
          tags.contains('pt')) {
        return true;
      }
      // Obras curadas pelo bot oficial possuem tradução bilíngue PT-BR + EN.
      return DaoStreamCurators.isOfficialCurator(work.creatorPubKey);
    }
    if (target == 'en') {
      if (orig.startsWith('en') ||
          slug.endsWith('-en') ||
          tags.contains('en')) {
        return true;
      }
      return DaoStreamCurators.isOfficialCurator(work.creatorPubKey);
    }
    return true;
  }

  /// Calcula pontuação de destaque ("Em Alta") combinando reviews reais
  /// (`kind: 35003`), capítulos em cache, curadoria oficial e frescor.
  static double computeTrendingScore({
    required WorkEntity work,
    required ({double average, int count}) rating,
    required int chapterCount,
    DateTime? now,
  }) {
    final current = (now ?? DateTime.now()).toUtc();
    final ageDays = current
        .difference(work.updatedAt.toUtc())
        .inHours
        .clamp(0, 24 * 365) /
        24.0;
    final recencyBoost = 25.0 / (1.0 + ageDays / 14.0);
    final reviewBoost = rating.count > 0
        ? (rating.average * 2.5) + (rating.count.clamp(0, 20) * 1.8)
        : 0.0;
    final chapterBoost = chapterCount.clamp(0, 40) * 0.45;
    final curatorBoost =
        DaoStreamCurators.isOfficialCurator(work.creatorPubKey) ? 6.0 : 0.0;
    return recencyBoost + reviewBoost + chapterBoost + curatorBoost;
  }

  /// Média bayesiana para ordenação "Melhor avaliados" (evita 1 review 10/10
  /// vencer 15 reviews 9.4/10).
  static double computeBayesianRating(({double average, int count}) rating) {
    if (rating.count <= 0) return 0.0;
    const priorMean = 7.0;
    const priorWeight = 2.0;
    return ((rating.average * rating.count) + (priorMean * priorWeight)) /
        (rating.count + priorWeight);
  }

  static List<WorkEntity> sortWorks({
    required List<WorkEntity> works,
    required CatalogSortOrder order,
    required WorkRatingLookup ratingLookup,
    required WorkChapterCountLookup chapterCountLookup,
    DateTime? now,
  }) {
    final copy = List<WorkEntity>.of(works);
    switch (order) {
      case CatalogSortOrder.recent:
        copy.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case CatalogSortOrder.titleAZ:
        copy.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case CatalogSortOrder.topRated:
        final scores = <String, double>{
          for (final w in copy)
            w.canonicalKey: computeBayesianRating(ratingLookup(w)),
        };
        copy.sort((a, b) {
          final cmp = (scores[b.canonicalKey] ?? 0.0).compareTo(
            scores[a.canonicalKey] ?? 0.0,
          );
          if (cmp != 0) return cmp;
          return b.updatedAt.compareTo(a.updatedAt);
        });
      case CatalogSortOrder.trending:
        final scores = <String, double>{
          for (final w in copy)
            w.canonicalKey: computeTrendingScore(
              work: w,
              rating: ratingLookup(w),
              chapterCount: chapterCountLookup(w),
              now: now,
            ),
        };
        copy.sort((a, b) {
          final cmp = (scores[b.canonicalKey] ?? 0.0).compareTo(
            scores[a.canonicalKey] ?? 0.0,
          );
          if (cmp != 0) return cmp;
          return b.updatedAt.compareTo(a.updatedAt);
        });
    }
    return List<WorkEntity>.unmodifiable(copy);
  }

  /// Seleciona o Top N de obras "Em Alta na Comunidade".
  static List<WorkEntity> buildTrendingSection({
    required List<WorkEntity> works,
    required WorkRatingLookup ratingLookup,
    required WorkChapterCountLookup chapterCountLookup,
    int limit = 10,
    DateTime? now,
  }) {
    final sorted = sortWorks(
      works: works,
      order: CatalogSortOrder.trending,
      ratingLookup: ratingLookup,
      chapterCountLookup: chapterCountLookup,
      now: now,
    );
    return List<WorkEntity>.unmodifiable(sorted.take(limit));
  }

  /// Gera recomendações personalizadas localmente com base nos gêneros das
  /// obras que o usuário favoritou, está lendo ou concluiu (excluindo as que
  /// já estão na biblioteca).
  static PersonalizedRecommendations buildRecommendations({
    required List<WorkEntity> works,
    required LibraryState library,
    required WorkRatingLookup ratingLookup,
    int limit = 10,
  }) {
    final genreWeights = <String, double>{};
    final genreNames = <String, String>{};
    final libraryKeys = <String>{};

    void accumulate(List<WorkEntity> list, double weight) {
      for (final w in list) {
        libraryKeys.add(w.canonicalKey);
        for (final g in w.genres) {
          genreWeights[g.id] = (genreWeights[g.id] ?? 0.0) + weight;
          genreNames[g.id] = g.name;
        }
      }
    }

    accumulate(library.worksIn(ReadingListCategory.favorites), 3.0);
    accumulate(library.worksIn(ReadingListCategory.reading), 2.0);
    accumulate(library.worksIn(ReadingListCategory.completed), 2.0);
    for (final w in library.worksIn(ReadingListCategory.planToRead)) {
      libraryKeys.add(w.canonicalKey);
    }
    for (final w in library.worksIn(ReadingListCategory.onHold)) {
      libraryKeys.add(w.canonicalKey);
    }
    for (final w in library.worksIn(ReadingListCategory.dropped)) {
      libraryKeys.add(w.canonicalKey);
    }

    if (genreWeights.isEmpty) {
      return const PersonalizedRecommendations();
    }

    final topGenreIds = genreWeights.entries.toList(growable: false)
      ..sort((a, b) => b.value.compareTo(a.value));
    final basedOnNames = topGenreIds
        .take(3)
        .map((e) => genreNames[e.key] ?? e.key)
        .toList(growable: false);

    final scored = <({WorkEntity work, double score})>[];
    for (final work in works) {
      if (libraryKeys.contains(work.canonicalKey)) continue;
      var score = 0.0;
      for (final g in work.genres) {
        score += genreWeights[g.id] ?? 0.0;
      }
      if (score <= 0) continue;
      final rating = ratingLookup(work);
      if (rating.count > 0) {
        score += rating.average * 0.35;
      }
      if (DaoStreamCurators.isOfficialCurator(work.creatorPubKey)) {
        score += 0.75;
      }
      scored.add((work: work, score: score));
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return b.work.updatedAt.compareTo(a.work.updatedAt);
    });

    return PersonalizedRecommendations(
      works: List<WorkEntity>.unmodifiable(
        scored.take(limit).map((e) => e.work),
      ),
      basedOnGenres: List<String>.unmodifiable(basedOnNames),
    );
  }
}

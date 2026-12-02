import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/chapter_comment.dart';
import '../../domain/entities/review.dart';

/// Stream acumulado e ordenado de capítulos (`kind: 35002`) de uma obra.
final workChaptersProvider = StreamProvider.autoDispose
    .family<List<ChapterEntity>, AddressableCoordinate>((ref, workCoord) async* {
      final repo = ref.watch(workRepositoryProvider);
      final byCoord = <String, ChapterEntity>{};

      yield const <ChapterEntity>[];
      await for (final chapter in repo.listenToChapters(workCoord)) {
        byCoord[chapter.coordinate.toTagValue()] = chapter;
        final sorted = byCoord.values.toList()
          ..sort((a, b) {
            final cmp = a.chapterNumber.compareTo(b.chapterNumber);
            return cmp != 0 ? cmp : a.publishedAt.compareTo(b.publishedAt);
          });
        yield List.unmodifiable(sorted);
      }
    });

/// Stream acumulado de reviews (`kind: 35003`) de uma obra.
final workReviewsProvider = StreamProvider.autoDispose
    .family<List<ReviewEntity>, AddressableCoordinate>((ref, workCoord) async* {
      final repo = ref.watch(workRepositoryProvider);
      final byAuthor = <String, ReviewEntity>{};

      yield const <ReviewEntity>[];
      await for (final review in repo.listenToReviews(workCoord)) {
        final prev = byAuthor[review.authorPubKey];
        if (prev == null || !review.createdAt.isBefore(prev.createdAt)) {
          byAuthor[review.authorPubKey] = review;
        }
        final sorted = byAuthor.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        yield List.unmodifiable(sorted);
      }
    });

/// Stream acumulado de comentários NIP-22 (`kind: 1111`) para obra ou capítulo.
final addressCommentsProvider = StreamProvider.autoDispose
    .family<List<ChapterCommentEntity>, AddressableCoordinate>((
      ref,
      rootAddress,
    ) async* {
      final repo = ref.watch(workRepositoryProvider);
      final byId = <String, ChapterCommentEntity>{};

      yield const <ChapterCommentEntity>[];
      await for (final comment in repo.listenToComments(rootAddress)) {
        byId[comment.id] = comment;
        final sorted = byId.values.toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        yield List.unmodifiable(sorted);
      }
    });

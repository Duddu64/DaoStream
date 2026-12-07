import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/mappers/review_mapper.dart';
import '../../data/mappers/work_mapper.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/work.dart';
import 'interaction_controller.dart';

/// Posts (`kind: 1`) publicados por um autor específico.
final userPostsProvider = StreamProvider.autoDispose
    .family<List<PostEntity>, String>((ref, pubKeyHex) async* {
      final normalized = pubKeyHex.trim().toLowerCase();
      if (!isValidHex64(normalized)) {
        yield const <PostEntity>[];
        return;
      }

      final deletedIds = ref.watch(deletedEventIdsProvider);
      final feedRepo = ref.watch(feedRepositoryProvider);
      final byId = <String, PostEntity>{};
      yield const <PostEntity>[];

      try {
        await for (final post in feedRepo.listenToFollowingFeed(
          authors: [normalized],
          limit: 50,
        )) {
          if (deletedIds.contains(post.id.toLowerCase())) continue;
          byId[post.id] = post;
          final sorted = byId.values.toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          yield List<PostEntity>.unmodifiable(sorted);
        }
      } catch (_) {
        // Mantém os posts já coletados caso algum relay falhe.
      }
    });

/// Obras (`kind: 35001`) publicadas por um criador específico.
final userWorksProvider = StreamProvider.autoDispose
    .family<List<WorkEntity>, String>((ref, pubKeyHex) async* {
      final normalized = pubKeyHex.trim().toLowerCase();
      if (!isValidHex64(normalized)) {
        yield const <WorkEntity>[];
        return;
      }

      final localStore = ref.watch(localEventStoreProvider);
      final byCoord = <String, WorkEntity>{};

      for (final cached in localStore.searchWorks(includeNsfw: true)) {
        if (cached.creatorPubKey.toLowerCase() == normalized) {
          byCoord[cached.coordinate.toTagValue()] = cached;
        }
      }
      List<WorkEntity> sortedSnapshot() {
        final list = byCoord.values.toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        return List<WorkEntity>.unmodifiable(list);
      }

      yield sortedSnapshot();

      try {
        final dataSource = ref.watch(nostrDataSourceProvider);
        await dataSource.initRelays();
        final mapper = WorkMapper();

        await for (final event in dataSource.subscribeFilters([
          NostrFilter(
            kinds: const [NostrKinds.daoStreamWork],
            authors: [normalized],
            limit: 50,
          ),
        ])) {
          if (!localStore.upsertEvent(event)) continue;
          final work = mapper.tryFromNostrEvent(event);
          if (work == null) continue;
          byCoord[work.coordinate.toTagValue()] = work;
          yield sortedSnapshot();
        }
      } catch (_) {
        // Mantém obras locais em caso de falha de rede.
      }
    });

/// Reviews (`kind: 35003`) escritas por um autor específico.
final userReviewsProvider = StreamProvider.autoDispose
    .family<List<ReviewEntity>, String>((ref, pubKeyHex) async* {
      final normalized = pubKeyHex.trim().toLowerCase();
      if (!isValidHex64(normalized)) {
        yield const <ReviewEntity>[];
        return;
      }

      final localStore = ref.watch(localEventStoreProvider);
      final byCoord = <String, ReviewEntity>{};
      yield const <ReviewEntity>[];

      try {
        final dataSource = ref.watch(nostrDataSourceProvider);
        await dataSource.initRelays();
        final mapper = ReviewMapper();

        await for (final event in dataSource.subscribeFilters([
          NostrFilter(
            kinds: const [NostrKinds.daoStreamReview],
            authors: [normalized],
            limit: 50,
          ),
        ])) {
          if (!localStore.upsertEvent(event)) continue;
          final review = mapper.tryFromNostrEvent(event);
          if (review == null) continue;
          byCoord[review.coordinate.toTagValue()] = review;
          final sorted = byCoord.values.toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          yield List<ReviewEntity>.unmodifiable(sorted);
        }
      } catch (_) {
        // Mantém reviews já coletadas.
      }
    });

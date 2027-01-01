import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/interaction.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/post.dart';
import 'auth_controller.dart';
import 'follow_controller.dart';
import 'interaction_controller.dart';
import 'preferences_controller.dart';

enum FeedTimelineMode { global, trending, following }

class FeedTimelineModeNotifier extends Notifier<FeedTimelineMode> {
  @override
  FeedTimelineMode build() => FeedTimelineMode.global;

  void setMode(FeedTimelineMode mode) => state = mode;
}

final feedTimelineModeProvider =
    NotifierProvider<FeedTimelineModeNotifier, FeedTimelineMode>(
      FeedTimelineModeNotifier.new,
    );

class FeedSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;

  void clear() => state = '';
}

final feedSearchQueryProvider =
    NotifierProvider<FeedSearchQueryNotifier, String>(
      FeedSearchQueryNotifier.new,
    );

class ActiveHashtagFilterNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void selectTag(String? tag) {
    final norm = tag?.trim().toLowerCase().replaceFirst('#', '');
    state = (norm == null || norm.isEmpty) ? null : norm;
  }

  void clear() => state = null;
}

final activeHashtagFilterProvider =
    NotifierProvider<ActiveHashtagFilterNotifier, String?>(
      ActiveHashtagFilterNotifier.new,
    );

class MutedPubKeysNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void mutePubKey(String pubkey) {
    final normalized = pubkey.trim().toLowerCase();
    if (state.contains(normalized)) return;
    state = Set.unmodifiable({...state, normalized});
  }

  void unmutePubKey(String pubkey) {
    final normalized = pubkey.trim().toLowerCase();
    if (!state.contains(normalized)) return;
    state = Set.unmodifiable(state.where((p) => p != normalized));
  }
}

final mutedPubKeysProvider =
    NotifierProvider<MutedPubKeysNotifier, Set<String>>(
      MutedPubKeysNotifier.new,
    );

/// Tempo máximo de espera pelo primeiro evento antes de sair do estado de loading.
final feedInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 4),
);

/// Janela de agrupamento (*coalescing*) de eventos em rajada no Feed para evitar rebuild storms.
final feedCoalesceWindowProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 150),
);

class ManhuaFeedNotifier extends AsyncNotifier<List<PostEntity>> {
  static const int maxBufferedPosts = 300;

  final Map<String, PostEntity> _postsById = <String, PostEntity>{};
  StreamSubscription<PostEntity>? _subscription;
  Timer? _initialTimeoutTimer;
  Timer? _emitCoalesceTimer;
  bool _dirty = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;

  bool get isLoadingMore => _isLoadingMore;
  bool get hasMore => _hasMore;

  @override
  Future<List<PostEntity>> build() {
    ref.onDispose(_cleanup);
    return _startSubscription();
  }

  Future<List<PostEntity>> _startSubscription() async {
    _cleanup();
    _postsById.clear();
    _isLoadingMore = false;
    _hasMore = true;

    final feedRepository = ref.watch(feedRepositoryProvider);
    final isFollowingMode = ref.watch(
      feedTimelineModeProvider.select((m) => m == FeedTimelineMode.following),
    );
    final activeHashtag = ref.watch(activeHashtagFilterProvider);
    final mutedPubKeys = ref.watch(mutedPubKeysProvider);
    final mutedWords = ref.watch(
      appPreferencesProvider.select((p) => p.mutedWords),
    );
    final deletedIds = ref.watch(deletedEventIdsProvider);
    final initialTimeout = ref.read(feedInitialTimeoutProvider);

    final activeMuteList = (mutedPubKeys.isEmpty && mutedWords.isEmpty)
        ? null
        : MuteListEntity(
            ownerPubKey: '',
            mutedPubKeys: mutedPubKeys,
            mutedWords: mutedWords,
            updatedAt: DateTime.now().toUtc(),
          );

    Stream<PostEntity> stream;
    if (isFollowingMode) {
      final session = ref.read(authControllerProvider).value;
      if (session == null || !session.isAuthenticated) {
        return const <PostEntity>[];
      }
      final followState = ref.watch(followControllerProvider);
      List<String> authors;
      if (followState.isHydrated) {
        authors = followState.followedPubKeys.toList(growable: false);
      } else {
        try {
          final followList = await ref
              .read(libraryRepositoryProvider)
              .listenToFollowList(session.pubKeyHex!)
              .first
              .timeout(initialTimeout);
          authors = followList.followedPubKeys.toList(growable: false);
        } on TimeoutException {
          authors = const <String>[];
        }
      }
      if (authors.isEmpty) return const <PostEntity>[];
      stream = feedRepository.listenToFollowingFeed(
        authors: authors,
        activeMuteList: activeMuteList,
      );
    } else {
      stream = feedRepository.listenToManhuaFeed(
        hashtags: activeHashtag != null
            ? <String>[activeHashtag]
            : const ['manhua', 'manga', 'webtoon'],
        activeMuteList: activeMuteList,
      );
    }

    final initialLoad = Completer<List<PostEntity>>();
    final coalesceWindow = ref.read(feedCoalesceWindowProvider);

    void flushPendingEmit() {
      _emitCoalesceTimer?.cancel();
      _emitCoalesceTimer = null;
      if (!_dirty) return;
      _dirty = false;
      state = AsyncData(_sortedSnapshot());
    }

    void scheduleCoalescedEmit() {
      _dirty = true;
      if (coalesceWindow <= Duration.zero) {
        flushPendingEmit();
        return;
      }
      _emitCoalesceTimer ??= Timer(coalesceWindow, flushPendingEmit);
    }

    void completeIfPending(List<PostEntity> items) {
      if (!initialLoad.isCompleted) {
        initialLoad.complete(items);
      }
    }

    _initialTimeoutTimer = Timer(initialTimeout, () {
      completeIfPending(_sortedSnapshot());
    });

    _subscription = stream.listen(
      (post) {
        if (mutedPubKeys.contains(post.authorPubKey.toLowerCase())) return;
        if (activeHashtag != null &&
            !post.tags.any((t) => t.name.toLowerCase() == activeHashtag)) {
          return;
        }
        if (activeMuteList != null &&
            activeMuteList.matchesContentOrTags(
              post.content,
              post.tags.map((t) => t.name),
            )) {
          return;
        }
        if (deletedIds.contains(post.id.toLowerCase())) return;
        final isNew = !_postsById.containsKey(post.id);
        _postsById[post.id] = post;
        if (!isNew) return;

        if (!initialLoad.isCompleted) {
          _initialTimeoutTimer?.cancel();
          initialLoad.complete(_sortedSnapshot());
        } else {
          scheduleCoalescedEmit();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        _initialTimeoutTimer?.cancel();
        if (!initialLoad.isCompleted) {
          initialLoad.completeError(error, stackTrace);
        } else if (_postsById.isEmpty) {
          state = AsyncError(error, stackTrace);
        }
      },
      onDone: () {
        _initialTimeoutTimer?.cancel();
        if (!initialLoad.isCompleted) {
          completeIfPending(_sortedSnapshot());
        } else {
          flushPendingEmit();
        }
      },
    );

    return initialLoad.future;
  }

  List<PostEntity> _sortedSnapshot() {
    final sorted = _postsById.values.toList()
      ..sort((a, b) {
        final cmp = b.createdAt.compareTo(a.createdAt);
        return cmp != 0 ? cmp : b.id.compareTo(a.id);
      });

    if (sorted.length > maxBufferedPosts) {
      final trimmed = sorted.sublist(0, maxBufferedPosts);
      _postsById
        ..clear()
        ..addEntries(trimmed.map((p) => MapEntry(p.id, p)));
      return List.unmodifiable(trimmed);
    }

    return List.unmodifiable(sorted);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_startSubscription);
  }

  /// Carrega página anterior de posts usando cursor temporal `until` (infinite scroll).
  /// Retorna quantos posts novos foram anexados.
  Future<int> loadMore({Duration? timeout}) async {
    if (_isLoadingMore || !_hasMore || _postsById.isEmpty) return 0;

    final oldest = _postsById.values
        .map((p) => p.createdAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final untilCursor = oldest.subtract(const Duration(seconds: 1));

    final feedRepository = ref.read(feedRepositoryProvider);
    final mode = ref.read(feedTimelineModeProvider);
    final mutedPubKeys = ref.read(mutedPubKeysProvider);
    final deletedIds = ref.read(deletedEventIdsProvider);
    final Duration pageTimeout =
        timeout ?? ref.read(feedInitialTimeoutProvider);

    final activeMuteList = mutedPubKeys.isEmpty
        ? null
        : MuteListEntity(
            ownerPubKey: '',
            mutedPubKeys: mutedPubKeys,
            updatedAt: DateTime.now().toUtc(),
          );

    Stream<PostEntity> pageStream;
    if (mode == FeedTimelineMode.following) {
      final followState = ref.read(followControllerProvider);
      final authors = followState.followedPubKeys.toList(growable: false);
      if (authors.isEmpty) {
        _hasMore = false;
        return 0;
      }
      pageStream = feedRepository.listenToFollowingFeed(
        authors: authors,
        limit: 30,
        until: untilCursor,
        activeMuteList: activeMuteList,
      );
    } else {
      pageStream = feedRepository.listenToManhuaFeed(
        limit: 30,
        until: untilCursor,
        activeMuteList: activeMuteList,
      );
    }

    _isLoadingMore = true;
    var added = 0;
    final completer = Completer<int>();
    StreamSubscription<PostEntity>? pageSub;
    Timer? pageTimer;

    void finish() {
      pageTimer?.cancel();
      pageSub?.cancel();
      _isLoadingMore = false;
      if (added == 0) _hasMore = false;
      if (added > 0) {
        state = AsyncData(_sortedSnapshot());
      }
      if (!completer.isCompleted) {
        completer.complete(added);
      }
    }

    pageTimer = Timer(pageTimeout, finish);
    pageSub = pageStream.listen(
      (post) {
        if (mutedPubKeys.contains(post.authorPubKey.toLowerCase())) return;
        if (deletedIds.contains(post.id.toLowerCase())) return;
        if (_postsById.containsKey(post.id)) return;
        _postsById[post.id] = post;
        added++;
      },
      onError: (_, _) => finish(),
      onDone: finish,
    );

    return completer.future;
  }

  void _cleanup() {
    _initialTimeoutTimer?.cancel();
    _initialTimeoutTimer = null;
    _emitCoalesceTimer?.cancel();
    _emitCoalesceTimer = null;
    _dirty = false;
    _subscription?.cancel();
    _subscription = null;
  }
}

final manhuaFeedProvider =
    AsyncNotifierProvider.autoDispose<ManhuaFeedNotifier, List<PostEntity>>(
      ManhuaFeedNotifier.new,
    );

/// Pontuação local de relevância ("Em Alta") para posts do Feed nas últimas 48h,
/// combinando interações em cache, riqueza de mídia/enquete/obra e frescor.
double computeFeedTrendingScore({
  required PostEntity post,
  required InteractionSummary summary,
  DateTime? now,
}) {
  final current = (now ?? DateTime.now()).toUtc();
  final ageHours =
      current.difference(post.createdAt.toUtc()).inMinutes.clamp(0, 60 * 24 * 30) /
      60.0;
  final engagement =
      summary.likesCount * 3.0 +
      summary.repostsCount * 4.0 +
      (summary.zapsSatsTotal > 0 ? 6.0 : 0.0);
  final richness =
      (post.hasImages ? 2.5 : 0.0) +
      (post.hasPoll ? 3.0 : 0.0) +
      (post.referencedWorkCoordinate != null ? 2.0 : 0.0) +
      (post.hasQuote ? 1.5 : 0.0);
  final recency = ageHours <= 48 ? (12.0 / (1.0 + ageHours / 12.0)) : 1.0;
  return engagement + richness + recency;
}

/// Posts filtrados pela busca instantânea do Feed e ordenados por "Em Alta"
/// quando [FeedTimelineMode.trending] está selecionado (0ms, zero tráfego extra).
final filteredFeedPostsProvider =
    Provider.autoDispose<AsyncValue<List<PostEntity>>>((ref) {
      final feedAsync = ref.watch(manhuaFeedProvider);
      final mode = ref.watch(feedTimelineModeProvider);
      final rawQuery = ref.watch(feedSearchQueryProvider);
      final interactions = ref.read(interactionBatchCoordinatorProvider);
      final query = rawQuery.trim().toLowerCase();

      return feedAsync.whenData((posts) {
        var result = posts;
        if (query.isNotEmpty) {
          final cleanTag = query.startsWith('#') ? query.substring(1) : query;
          result = posts
              .where((post) {
                if (post.content.toLowerCase().contains(query)) return true;
                if (post.tags.any((t) => t.name.toLowerCase().contains(cleanTag))) {
                  return true;
                }
                if (post.referencedManhuaId?.toLowerCase().contains(query) ==
                    true) {
                  return true;
                }
                return false;
              })
              .toList(growable: false);
        }

        if (mode == FeedTimelineMode.trending) {
          final scores = <String, double>{
            for (final p in result)
              p.id: computeFeedTrendingScore(
                post: p,
                summary: interactions.summaryFor(p.id),
              ),
          };
          final sorted = List<PostEntity>.of(result)
            ..sort((a, b) {
              final cmp = (scores[b.id] ?? 0.0).compareTo(scores[a.id] ?? 0.0);
              return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
            });
          return List<PostEntity>.unmodifiable(sorted);
        }

        return result;
      });
    });

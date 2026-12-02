import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/post.dart';

/// Tempo máximo de espera pelo primeiro evento antes de sair do estado de loading.
final feedInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 4),
);

class ManhuaFeedNotifier extends AsyncNotifier<List<PostEntity>> {
  static const int maxBufferedPosts = 300;

  final Map<String, PostEntity> _postsById = <String, PostEntity>{};
  StreamSubscription<PostEntity>? _subscription;
  Timer? _initialTimeoutTimer;

  @override
  Future<List<PostEntity>> build() {
    ref.onDispose(_cleanup);
    return _startSubscription();
  }

  Future<List<PostEntity>> _startSubscription() {
    _cleanup();
    _postsById.clear();

    final feedRepository = ref.watch(feedRepositoryProvider);
    final initialTimeout = ref.read(feedInitialTimeoutProvider);
    final initialLoad = Completer<List<PostEntity>>();

    void completeIfPending(List<PostEntity> items) {
      if (!initialLoad.isCompleted) {
        initialLoad.complete(items);
      }
    }

    _initialTimeoutTimer = Timer(initialTimeout, () {
      completeIfPending(_sortedSnapshot());
    });

    _subscription = feedRepository.listenToManhuaFeed().listen(
      (post) {
        final isNew = !_postsById.containsKey(post.id);
        _postsById[post.id] = post;
        if (!isNew) return;

        final snapshot = _sortedSnapshot();
        if (!initialLoad.isCompleted) {
          _initialTimeoutTimer?.cancel();
          initialLoad.complete(snapshot);
        } else {
          state = AsyncData(snapshot);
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
        completeIfPending(_sortedSnapshot());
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

  void _cleanup() {
    _initialTimeoutTimer?.cancel();
    _initialTimeoutTimer = null;
    _subscription?.cancel();
    _subscription = null;
  }
}

final manhuaFeedProvider =
    AsyncNotifierProvider.autoDispose<ManhuaFeedNotifier, List<PostEntity>>(
      ManhuaFeedNotifier.new,
    );

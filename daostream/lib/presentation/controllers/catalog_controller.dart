import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/work.dart';
import 'preferences_controller.dart';

class CatalogFilterState {
  final String query;
  final WorkType? workType;
  final String? genreSlug;
  final WorkStatus? status;
  final bool includeNsfw;
  final bool curatedOnly;

  const CatalogFilterState({
    this.query = '',
    this.workType,
    this.genreSlug,
    this.status,
    this.includeNsfw = false,
    this.curatedOnly = false,
  });

  bool get hasActiveFilters =>
      query.trim().isNotEmpty ||
      workType != null ||
      genreSlug != null ||
      status != null ||
      curatedOnly;

  CatalogFilterState copyWith({
    String? query,
    WorkType? workType,
    bool clearWorkType = false,
    String? genreSlug,
    bool clearGenreSlug = false,
    WorkStatus? status,
    bool clearStatus = false,
    bool? includeNsfw,
    bool? curatedOnly,
  }) {
    return CatalogFilterState(
      query: query ?? this.query,
      workType: clearWorkType ? null : (workType ?? this.workType),
      genreSlug: clearGenreSlug ? null : (genreSlug ?? this.genreSlug),
      status: clearStatus ? null : (status ?? this.status),
      includeNsfw: includeNsfw ?? this.includeNsfw,
      curatedOnly: curatedOnly ?? this.curatedOnly,
    );
  }
}

class CatalogFilterNotifier extends Notifier<CatalogFilterState> {
  @override
  CatalogFilterState build() {
    final includeNsfw = ref.watch(
      appPreferencesProvider.select((p) => p.includeNsfw),
    );
    return CatalogFilterState(includeNsfw: includeNsfw);
  }

  void setQuery(String query) => state = state.copyWith(query: query);

  void setWorkType(WorkType? type) => state = type == null
      ? state.copyWith(clearWorkType: true)
      : state.copyWith(workType: type);

  void setGenre(String? slug) => state = slug == null
      ? state.copyWith(clearGenreSlug: true)
      : state.copyWith(genreSlug: slug);

  void setStatus(WorkStatus? status) => state = status == null
      ? state.copyWith(clearStatus: true)
      : state.copyWith(status: status);

  void setIncludeNsfw(bool value) => state = state.copyWith(includeNsfw: value);

  void setCuratedOnly(bool value) => state = state.copyWith(curatedOnly: value);

  void toggleCuratedOnly() =>
      state = state.copyWith(curatedOnly: !state.curatedOnly);

  void clearAll() => state = CatalogFilterState(includeNsfw: state.includeNsfw);
}

final catalogFilterProvider =
    NotifierProvider<CatalogFilterNotifier, CatalogFilterState>(
      CatalogFilterNotifier.new,
    );

final catalogInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// Janela de *coalescing* de rajadas de obras no catálogo para manter 60 FPS.
final catalogCoalesceWindowProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 150),
);

class CatalogWorksNotifier extends AsyncNotifier<List<WorkEntity>> {
  final Map<String, WorkEntity> _worksByKey = <String, WorkEntity>{};
  StreamSubscription<WorkEntity>? _sub;
  Timer? _timeout;
  Timer? _emitCoalesceTimer;
  bool _dirty = false;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  bool _isSearchingRemote = false;

  bool get isLoadingMore => _isLoadingMore;
  bool get hasMore => _hasMore;
  bool get isSearchingRemote => _isSearchingRemote;

  @override
  Future<List<WorkEntity>> build() {
    ref.onDispose(_cleanup);
    return _startListening();
  }

  Future<List<WorkEntity>> _startListening() {
    _cleanup();
    _worksByKey.clear();
    _isLoadingMore = false;
    _hasMore = true;

    final repo = ref.watch(workRepositoryProvider);
    final initialTimeout = ref.read(catalogInitialTimeoutProvider);

    for (final cached in repo.searchLocalWorks(includeNsfw: true)) {
      _worksByKey[cached.canonicalKey] = cached;
    }

    final initialLoad = Completer<List<WorkEntity>>();
    if (_worksByKey.isNotEmpty) {
      initialLoad.complete(_sortedSnapshot());
    } else {
      _timeout = Timer(initialTimeout, () {
        if (!initialLoad.isCompleted) {
          initialLoad.complete(_sortedSnapshot());
        }
      });
    }

    final coalesceWindow = ref.read(catalogCoalesceWindowProvider);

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

    _sub = repo.listenToWorks().listen(
      (work) {
        _worksByKey[work.canonicalKey] = work;
        if (!initialLoad.isCompleted) {
          _timeout?.cancel();
          initialLoad.complete(_sortedSnapshot());
        } else {
          scheduleCoalescedEmit();
        }
      },
      onError: (Object error, StackTrace st) {
        _timeout?.cancel();
        if (!initialLoad.isCompleted) {
          initialLoad.completeError(error, st);
        } else if (_worksByKey.isEmpty) {
          state = AsyncError(error, st);
        }
      },
      onDone: () {
        _timeout?.cancel();
        if (!initialLoad.isCompleted) {
          initialLoad.complete(_sortedSnapshot());
        } else {
          flushPendingEmit();
        }
      },
    );

    return initialLoad.future;
  }

  List<WorkEntity> _sortedSnapshot() {
    final list = _worksByKey.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List.unmodifiable(list);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_startListening);
  }

  /// Paginação infinita do catálogo via cursor `until`.
  Future<int> loadMore({Duration? timeout}) async {
    if (_isLoadingMore || !_hasMore || _worksByKey.isEmpty) return 0;

    final oldest = _worksByKey.values
        .map((w) => w.updatedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final untilCursor = oldest.subtract(const Duration(seconds: 1));
    final repo = ref.read(workRepositoryProvider);
    final Duration pageTimeout =
        timeout ?? ref.read(catalogInitialTimeoutProvider);

    _isLoadingMore = true;
    var added = 0;
    final completer = Completer<int>();
    StreamSubscription<WorkEntity>? pageSub;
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
    pageSub = repo
        .listenToWorks(limit: 30, until: untilCursor)
        .listen(
          (work) {
            if (_worksByKey.containsKey(work.canonicalKey)) return;
            _worksByKey[work.canonicalKey] = work;
            added++;
          },
          onError: (_, _) => finish(),
          onDone: finish,
        );

    return completer.future;
  }

  /// Busca remota em relays compatíveis com **NIP-50 (`search`)**,
  /// mesclando os resultados diretamente no catálogo local.
  Future<int> searchRemoteNip50(String query, {Duration? timeout}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || _isSearchingRemote) return 0;

    final repo = ref.read(workRepositoryProvider);
    final Duration searchTimeout =
        timeout ?? ref.read(catalogInitialTimeoutProvider);

    _isSearchingRemote = true;
    var found = 0;
    final completer = Completer<int>();
    StreamSubscription<WorkEntity>? searchSub;
    Timer? searchTimer;

    void finish() {
      searchTimer?.cancel();
      searchSub?.cancel();
      _isSearchingRemote = false;
      if (found > 0) {
        state = AsyncData(_sortedSnapshot());
      }
      if (!completer.isCompleted) {
        completer.complete(found);
      }
    }

    searchTimer = Timer(searchTimeout, finish);
    searchSub = repo
        .listenToWorks(search: trimmed, limit: 30)
        .listen(
          (work) {
            _worksByKey[work.canonicalKey] = work;
            found++;
          },
          onError: (_, _) => finish(),
          onDone: finish,
        );

    return completer.future;
  }

  void registerLocalWork(WorkEntity work) {
    _worksByKey[work.canonicalKey] = work;
    state = AsyncData(_sortedSnapshot());
  }

  void _cleanup() {
    _timeout?.cancel();
    _timeout = null;
    _emitCoalesceTimer?.cancel();
    _emitCoalesceTimer = null;
    _dirty = false;
    _sub?.cancel();
    _sub = null;
  }
}

final catalogWorksProvider =
    AsyncNotifierProvider.autoDispose<CatalogWorksNotifier, List<WorkEntity>>(
      CatalogWorksNotifier.new,
    );

/// Combina os resultados carregados com os filtros locais instantâneos.
final filteredCatalogWorksProvider =
    Provider.autoDispose<AsyncValue<List<WorkEntity>>>((ref) {
      final worksAsync = ref.watch(catalogWorksProvider);
      final filter = ref.watch(catalogFilterProvider);

      return worksAsync.whenData((works) {
        final q = filter.query.trim().toLowerCase();
        return works
            .where((work) {
              if (!filter.includeNsfw &&
                  work.contentRating == ContentRating.nsfw) {
                return false;
              }
              if (filter.curatedOnly &&
                  !DaoStreamCurators.isOfficialCurator(work.creatorPubKey)) {
                return false;
              }
              if (filter.workType != null && work.workType != filter.workType) {
                return false;
              }
              if (filter.status != null && work.status != filter.status) {
                return false;
              }
              if (filter.genreSlug != null &&
                  !work.genres.any((g) => g.id == filter.genreSlug)) {
                return false;
              }
              if (q.isNotEmpty) {
                final haystack = [
                  work.title,
                  ...work.altTitles.map((a) => a.title),
                  ...work.authors.map((a) => a.name),
                  ...work.artists.map((a) => a.name),
                  work.summary,
                  ...work.genres.map((g) => '${g.id} ${g.name}'),
                  ...work.freeTags,
                ].join(' ').toLowerCase();
                if (!haystack.contains(q)) return false;
              }
              return true;
            })
            .toList(growable: false);
      });
    });

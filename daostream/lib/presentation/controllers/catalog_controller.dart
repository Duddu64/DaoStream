import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/work.dart';

class CatalogFilterState {
  final String query;
  final WorkType? workType;
  final String? genreSlug;
  final WorkStatus? status;
  final bool includeNsfw;

  const CatalogFilterState({
    this.query = '',
    this.workType,
    this.genreSlug,
    this.status,
    this.includeNsfw = false,
  });

  bool get hasActiveFilters =>
      query.trim().isNotEmpty ||
      workType != null ||
      genreSlug != null ||
      status != null;

  CatalogFilterState copyWith({
    String? query,
    WorkType? workType,
    bool clearWorkType = false,
    String? genreSlug,
    bool clearGenreSlug = false,
    WorkStatus? status,
    bool clearStatus = false,
    bool? includeNsfw,
  }) {
    return CatalogFilterState(
      query: query ?? this.query,
      workType: clearWorkType ? null : (workType ?? this.workType),
      genreSlug: clearGenreSlug ? null : (genreSlug ?? this.genreSlug),
      status: clearStatus ? null : (status ?? this.status),
      includeNsfw: includeNsfw ?? this.includeNsfw,
    );
  }
}

class CatalogFilterNotifier extends Notifier<CatalogFilterState> {
  @override
  CatalogFilterState build() => const CatalogFilterState();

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

  void clearAll() => state = const CatalogFilterState();
}

final catalogFilterProvider =
    NotifierProvider<CatalogFilterNotifier, CatalogFilterState>(
      CatalogFilterNotifier.new,
    );

final catalogInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

class CatalogWorksNotifier extends AsyncNotifier<List<WorkEntity>> {
  final Map<String, WorkEntity> _worksByKey = <String, WorkEntity>{};
  StreamSubscription<WorkEntity>? _sub;
  Timer? _timeout;

  @override
  Future<List<WorkEntity>> build() {
    ref.onDispose(_cleanup);
    return _startListening();
  }

  Future<List<WorkEntity>> _startListening() {
    _cleanup();
    _worksByKey.clear();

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

    _sub = repo.listenToWorks().listen(
      (work) {
        _worksByKey[work.canonicalKey] = work;
        final snapshot = _sortedSnapshot();
        if (!initialLoad.isCompleted) {
          _timeout?.cancel();
          initialLoad.complete(snapshot);
        } else {
          state = AsyncData(snapshot);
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

  void registerLocalWork(WorkEntity work) {
    _worksByKey[work.canonicalKey] = work;
    state = AsyncData(_sortedSnapshot());
  }

  void _cleanup() {
    _timeout?.cancel();
    _timeout = null;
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

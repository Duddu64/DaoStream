import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/datasources/cache_persistence.dart';
import '../../data/datasources/library_local_store.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/reading_progress.dart';
import '../../domain/entities/work.dart';
import 'auth_controller.dart';
import 'reading_streak_controller.dart';

final libraryPersistenceProvider = Provider<ICachePersistence>(
  (ref) => createDefaultCachePersistence(fileName: 'daostream_library_v1.json'),
);

final libraryLocalStoreProvider = Provider<LibraryLocalStore>(
  (ref) => LibraryLocalStore(
    persistence: ref.read(libraryPersistenceProvider),
  ),
);

final libraryProgressSyncDebounceProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

class LibraryState {
  final Map<ReadingListCategory, List<WorkEntity>> worksByCategory;
  final Map<String, ReadingProgressEntity> progressByWorkKey;
  final bool isHydrated;
  final bool isSyncingRemote;
  final DateTime? lastSyncedAt;

  const LibraryState({
    this.worksByCategory = const {},
    this.progressByWorkKey = const {},
    this.isHydrated = false,
    this.isSyncingRemote = false,
    this.lastSyncedAt,
  });

  LibraryState copyWith({
    Map<ReadingListCategory, List<WorkEntity>>? worksByCategory,
    Map<String, ReadingProgressEntity>? progressByWorkKey,
    bool? isHydrated,
    bool? isSyncingRemote,
    DateTime? lastSyncedAt,
  }) {
    return LibraryState(
      worksByCategory: worksByCategory ?? this.worksByCategory,
      progressByWorkKey: progressByWorkKey ?? this.progressByWorkKey,
      isHydrated: isHydrated ?? this.isHydrated,
      isSyncingRemote: isSyncingRemote ?? this.isSyncingRemote,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }

  List<WorkEntity> worksIn(ReadingListCategory category) =>
      worksByCategory[category] ?? const [];

  ReadingListCategory? categoryOf(AddressableCoordinate workCoord) {
    for (final entry in worksByCategory.entries) {
      if (entry.key == ReadingListCategory.favorites) continue;
      if (entry.value.any((w) => w.coordinate == workCoord)) {
        return entry.key;
      }
    }
    return null;
  }

  bool isFavorite(AddressableCoordinate workCoord) =>
      worksIn(ReadingListCategory.favorites)
          .any((w) => w.coordinate == workCoord);

  ReadingProgressEntity? progressFor(AddressableCoordinate workCoord) =>
      progressByWorkKey[workCoord.toTagValue()];

  WorkEntity? findWorkByCoordinate(AddressableCoordinate coord) {
    for (final works in worksByCategory.values) {
      for (final work in works) {
        if (work.coordinate == coord) return work;
      }
    }
    return null;
  }
}

class LibraryController extends Notifier<LibraryState> {
  StreamSubscription<ReadingListEntity>? _listsSub;
  StreamSubscription<ReadingProgressEntity>? _progressSub;
  final Map<String, Timer> _progressDebounceTimers = <String, Timer>{};
  bool _localHydrationStarted = false;
  bool _disposed = false;
  String? _syncedPubKey;

  @override
  LibraryState build() {
    _disposed = false;
    ref.onDispose(_cleanup);

    ref.listen<AsyncValue<AuthSessionState>>(
      authControllerProvider,
      (_, next) {
        if (_disposed) return;
        _handleAuthSession(next.value);
      },
    );

    Future<void>.microtask(() {
      if (_disposed) return;
      _handleAuthSession(ref.read(authControllerProvider).value);
    });

    if (!_localHydrationStarted) {
      _localHydrationStarted = true;
      unawaited(hydrateFromLocal());
    }

    return const LibraryState();
  }

  void _handleAuthSession(AuthSessionState? session) {
    if (session != null && session.isAuthenticated) {
      if (_syncedPubKey != session.pubKeyHex) {
        _startRemoteSync(session);
      }
    } else {
      _cancelRemoteSubscriptions();
      _syncedPubKey = null;
    }
  }

  /// Hidrata imediatamente as listas e progresso salvos no disco local.
  Future<void> hydrateFromLocal() async {
    final snapshot = await ref.read(libraryLocalStoreProvider).load();
    if (_disposed) return;

    final mergedLists = <ReadingListCategory, List<WorkEntity>>{
      for (final entry in snapshot.worksByCategory.entries)
        entry.key: List<WorkEntity>.of(entry.value),
    };
    for (final entry in state.worksByCategory.entries) {
      final bucket = mergedLists.putIfAbsent(entry.key, () => <WorkEntity>[]);
      for (final work in entry.value) {
        if (!bucket.any((w) => w.coordinate == work.coordinate)) {
          bucket.insert(0, work);
        }
      }
    }

    final mergedProgress = Map<String, ReadingProgressEntity>.of(
      snapshot.progressByWorkKey,
    );
    for (final entry in state.progressByWorkKey.entries) {
      final existing = mergedProgress[entry.key];
      if (existing == null ||
          entry.value.updatedAt.isAfter(existing.updatedAt)) {
        mergedProgress[entry.key] = entry.value;
      }
    }

    state = state.copyWith(
      worksByCategory: _freezeWorkMap(mergedLists),
      progressByWorkKey: Map<String, ReadingProgressEntity>.unmodifiable(
        mergedProgress,
      ),
      isHydrated: true,
    );
  }

  /// Força uma nova sincronização das listas NIP-51 (`30003`) e progresso NIP-78 (`30078`).
  Future<void> refreshFromRelays() async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      await hydrateFromLocal();
      return;
    }
    _startRemoteSync(session);
  }

  void _startRemoteSync(AuthSessionState session) {
    _cancelRemoteSubscriptions();
    _syncedPubKey = session.pubKeyHex;
    state = state.copyWith(isSyncingRemote: true);

    final repo = ref.read(libraryRepositoryProvider);
    final localEventStore = ref.read(localEventStoreProvider);

    _listsSub = repo
        .listenToReadingLists(session.pubKeyHex!)
        .listen(
          (remoteList) {
            if (_disposed) return;
            if (remoteList.category == ReadingListCategory.custom) return;
            final resolvedWorks = <WorkEntity>[];
            for (final coord in remoteList.workCoordinates) {
              final resolved =
                  localEventStore.getWork(coord) ??
                  state.findWorkByCoordinate(coord) ??
                  WorkEntity(
                    id: coord.identifier,
                    coordinate: coord,
                    creatorPubKey: coord.pubkey,
                    title: coord.identifier,
                    updatedAt: remoteList.updatedAt,
                  );
              if (!resolvedWorks.any((w) => w.coordinate == resolved.coordinate)) {
                resolvedWorks.add(resolved);
              }
            }

            final nextMap = Map<ReadingListCategory, List<WorkEntity>>.of(
              state.worksByCategory,
            )..[remoteList.category] = List<WorkEntity>.unmodifiable(resolvedWorks);

            state = state.copyWith(
              worksByCategory: Map<ReadingListCategory, List<WorkEntity>>.unmodifiable(
                nextMap,
              ),
              isSyncingRemote: false,
              lastSyncedAt: DateTime.now().toUtc(),
            );
            unawaited(_persistLocalSnapshot());
          },
          onError: (_) {
            if (_disposed) return;
            state = state.copyWith(isSyncingRemote: false);
          },
          onDone: () {
            if (_disposed) return;
            state = state.copyWith(isSyncingRemote: false);
          },
        );

    _progressSub = repo
        .listenToReadingProgress(session.signer!)
        .listen(
          (remoteProgress) {
            if (_disposed) return;
            final key = remoteProgress.workCoordinate.toTagValue();
            final current = state.progressByWorkKey[key];
            if (current != null &&
                !remoteProgress.updatedAt.isAfter(current.updatedAt)) {
              return;
            }

            final nextProgress = Map<String, ReadingProgressEntity>.of(
              state.progressByWorkKey,
            )..[key] = remoteProgress;

            state = state.copyWith(
              progressByWorkKey: Map<String, ReadingProgressEntity>.unmodifiable(
                nextProgress,
              ),
              isSyncingRemote: false,
              lastSyncedAt: DateTime.now().toUtc(),
            );
            unawaited(_persistLocalSnapshot());
          },
          onError: (_) {
            if (_disposed) return;
            state = state.copyWith(isSyncingRemote: false);
          },
          onDone: () {
            if (_disposed) return;
            state = state.copyWith(isSyncingRemote: false);
          },
        );
  }

  /// Atualiza metadados completos de uma obra caso ela já esteja na biblioteca
  /// (por exemplo, após carregar o evento `kind: 35001` completo dos relays).
  void hydrateWorkMetadata(WorkEntity work) {
    var changed = false;
    final nextMap = <ReadingListCategory, List<WorkEntity>>{};
    for (final entry in state.worksByCategory.entries) {
      final updated = entry.value.map((existing) {
        if (existing.coordinate == work.coordinate && existing != work) {
          changed = true;
          return work;
        }
        return existing;
      }).toList(growable: false);
      nextMap[entry.key] = List<WorkEntity>.unmodifiable(updated);
    }
    if (!changed) return;
    state = state.copyWith(
      worksByCategory: Map<ReadingListCategory, List<WorkEntity>>.unmodifiable(
        nextMap,
      ),
    );
    unawaited(_persistLocalSnapshot());
  }

  /// Define o status de leitura principal da obra (Lendo / Pretendo ler / Concluído / etc.)
  /// e sincroniza via NIP-51 (`kind: 30003`) caso o usuário esteja autenticado.
  Future<void> setWorkStatusCategory(
    WorkEntity work,
    ReadingListCategory targetCategory,
  ) async {
    final affectedCategories = <ReadingListCategory>{targetCategory};
    final nextMap = <ReadingListCategory, List<WorkEntity>>{
      for (final entry in state.worksByCategory.entries)
        entry.key: List<WorkEntity>.of(entry.value),
    };

    if (targetCategory == ReadingListCategory.favorites) {
      final favs = nextMap.putIfAbsent(
        ReadingListCategory.favorites,
        () => <WorkEntity>[],
      );
      final exists = favs.any((w) => w.coordinate == work.coordinate);
      if (exists) {
        favs.removeWhere((w) => w.coordinate == work.coordinate);
      } else {
        favs.insert(0, work);
      }
    } else {
      for (final cat in ReadingListCategory.values) {
        if (cat == ReadingListCategory.favorites ||
            cat == ReadingListCategory.custom) {
          continue;
        }
        final list = nextMap[cat];
        if (list != null && list.any((w) => w.coordinate == work.coordinate)) {
          list.removeWhere((w) => w.coordinate == work.coordinate);
          affectedCategories.add(cat);
        }
      }
      final bucket = nextMap.putIfAbsent(targetCategory, () => <WorkEntity>[]);
      bucket.insert(0, work);
    }

    state = state.copyWith(
      worksByCategory: _freezeWorkMap(nextMap),
    );

    await _persistLocalSnapshot();
    for (final cat in affectedCategories) {
      await _syncListToRelaysIfSignedIn(cat);
    }
  }

  Future<void> removeWorkFromCategory(
    AddressableCoordinate coord,
    ReadingListCategory category,
  ) async {
    final current = state.worksByCategory[category];
    if (current == null) return;

    final updated = current
        .where((w) => w.coordinate != coord)
        .toList(growable: false);
    final nextMap = Map<ReadingListCategory, List<WorkEntity>>.of(
      state.worksByCategory,
    )..[category] = List<WorkEntity>.unmodifiable(updated);

    state = state.copyWith(
      worksByCategory: Map<ReadingListCategory, List<WorkEntity>>.unmodifiable(
        nextMap,
      ),
    );

    await _persistLocalSnapshot();
    await _syncListToRelaysIfSignedIn(category);
  }

  void updateReadingProgress({
    required WorkEntity work,
    required ChapterEntity chapter,
    required int currentPage,
    required double scrollRatio,
    bool markChapterRead = false,
  }) {
    final key = work.coordinate.toTagValue();
    final existing = state.progressByWorkKey[key];
    final readChapters = <String>{
      ...?existing?.readChapters,
      if (markChapterRead) chapter.chapterNumberRaw,
    };

    final updated = ReadingProgressEntity(
      workCoordinate: work.coordinate,
      externalId: work.externalIds.isNotEmpty ? work.externalIds.first : null,
      lastChapterCoordinate: chapter.coordinate,
      lastChapterNumber: chapter.chapterNumberRaw,
      currentPage: currentPage,
      scrollRatio: scrollRatio.clamp(0.0, 1.0),
      readChapters: Set.unmodifiable(readChapters),
      updatedAt: DateTime.now().toUtc(),
    );

    final nextProgress = Map<String, ReadingProgressEntity>.of(
      state.progressByWorkKey,
    )..[key] = updated;

    state = state.copyWith(
      progressByWorkKey: Map<String, ReadingProgressEntity>.unmodifiable(
        nextProgress,
      ),
    );

    unawaited(_persistLocalSnapshot());
    _scheduleProgressRelaySync(key, updated, immediate: markChapterRead);
    ref.read(readingStreakProvider.notifier).recordRead(
      work: work,
      chapter: chapter,
      page: currentPage,
    );
  }

  Future<void> clearLocalLibrary() async {
    state = const LibraryState(isHydrated: true);
    await ref.read(libraryLocalStoreProvider).clear();
  }

  void _scheduleProgressRelaySync(
    String workKey,
    ReadingProgressEntity progress, {
    bool immediate = false,
  }) {
    _progressDebounceTimers[workKey]?.cancel();
    _progressDebounceTimers.remove(workKey);

    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) return;

    if (immediate) {
      _syncProgressToRelaysIfSignedIn(progress);
      return;
    }

    final debounce = ref.read(libraryProgressSyncDebounceProvider);
    _progressDebounceTimers[workKey] = Timer(debounce, () {
      _progressDebounceTimers.remove(workKey);
      if (_disposed) return;
      _syncProgressToRelaysIfSignedIn(progress);
    });
  }

  void _syncProgressToRelaysIfSignedIn(ReadingProgressEntity progress) {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) return;
    ref
        .read(libraryRepositoryProvider)
        .saveReadingProgress(progress: progress, signer: session.signer!)
        .catchError((_) {});
  }

  Future<void> _syncListToRelaysIfSignedIn(ReadingListCategory category) async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) return;
    if (category == ReadingListCategory.custom) return;

    final works = state.worksIn(category);
    final list = ReadingListEntity(
      id: '',
      coordinate: AddressableCoordinate(
        kind: NostrKinds.bookmarkSet,
        pubkey: session.pubKeyHex!,
        identifier: category.reservedDTag,
      ),
      ownerPubKey: session.pubKeyHex!,
      dTag: category.reservedDTag,
      category: category,
      title: category.defaultTitle,
      workCoordinates: works.map((w) => w.coordinate).toList(growable: false),
      updatedAt: DateTime.now().toUtc(),
    );

    try {
      await ref.read(libraryRepositoryProvider).saveReadingList(
        list: list,
        signer: session.signer!,
      );
    } catch (e) {
      // Estado otimista permanece salvo localmente; reconciliação ocorrerá na próxima sync.
      ref.read(appLoggerProvider).warning(
        'LibraryController',
        'Failed to publish NIP-51 reading list (kept local optimistic state)',
        error: e,
      );
    }
  }

  /// Restaura listas e progresso a partir de um backup `.json` (modo mesclar ou substituir).
  Future<void> restoreFromBackup(
    LibrarySnapshotData incoming, {
    bool replace = false,
  }) async {
    if (replace) {
      state = state.copyWith(
        worksByCategory: _freezeWorkMap(incoming.worksByCategory),
        progressByWorkKey: Map<String, ReadingProgressEntity>.unmodifiable(
          incoming.progressByWorkKey,
        ),
        isHydrated: true,
      );
      await _persistLocalSnapshot();
      return;
    }

    final mergedLists = <ReadingListCategory, List<WorkEntity>>{
      for (final entry in state.worksByCategory.entries)
        entry.key: List<WorkEntity>.of(entry.value),
    };
    for (final entry in incoming.worksByCategory.entries) {
      final bucket = mergedLists.putIfAbsent(entry.key, () => <WorkEntity>[]);
      for (final work in entry.value) {
        if (!bucket.any((w) => w.coordinate == work.coordinate)) {
          bucket.add(work);
        }
      }
    }

    final mergedProgress = Map<String, ReadingProgressEntity>.of(
      state.progressByWorkKey,
    );
    for (final entry in incoming.progressByWorkKey.entries) {
      final existing = mergedProgress[entry.key];
      if (existing == null ||
          entry.value.updatedAt.isAfter(existing.updatedAt)) {
        mergedProgress[entry.key] = entry.value;
      }
    }

    state = state.copyWith(
      worksByCategory: _freezeWorkMap(mergedLists),
      progressByWorkKey: Map<String, ReadingProgressEntity>.unmodifiable(
        mergedProgress,
      ),
      isHydrated: true,
    );
    await _persistLocalSnapshot();
  }

  Future<void> _persistLocalSnapshot() {
    return ref.read(libraryLocalStoreProvider).save(
      LibrarySnapshotData(
        worksByCategory: state.worksByCategory,
        progressByWorkKey: state.progressByWorkKey,
      ),
    );
  }

  void _cancelRemoteSubscriptions() {
    _listsSub?.cancel();
    _listsSub = null;
    _progressSub?.cancel();
    _progressSub = null;
  }

  void _cleanup() {
    _disposed = true;
    _cancelRemoteSubscriptions();
    for (final timer in _progressDebounceTimers.values) {
      timer.cancel();
    }
    _progressDebounceTimers.clear();
  }

  Map<ReadingListCategory, List<WorkEntity>> _freezeWorkMap(
    Map<ReadingListCategory, List<WorkEntity>> source,
  ) {
    return Map<ReadingListCategory, List<WorkEntity>>.unmodifiable({
      for (final entry in source.entries)
        entry.key: List<WorkEntity>.unmodifiable(entry.value),
    });
  }
}

final libraryControllerProvider =
    NotifierProvider<LibraryController, LibraryState>(LibraryController.new);

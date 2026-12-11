import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/community_theme.dart';
import '../theme/app_theme.dart';
import 'interaction_controller.dart';

class ThemeStoreFilterState {
  final String query;
  final AppThemeMode? mode;
  final bool withWallpaperOnly;
  final bool curatedOnly;

  const ThemeStoreFilterState({
    this.query = '',
    this.mode,
    this.withWallpaperOnly = false,
    this.curatedOnly = false,
  });

  bool get hasActiveFilters =>
      query.trim().isNotEmpty ||
      mode != null ||
      withWallpaperOnly ||
      curatedOnly;

  ThemeStoreFilterState copyWith({
    String? query,
    AppThemeMode? mode,
    bool clearMode = false,
    bool? withWallpaperOnly,
    bool? curatedOnly,
  }) {
    return ThemeStoreFilterState(
      query: query ?? this.query,
      mode: clearMode ? null : (mode ?? this.mode),
      withWallpaperOnly: withWallpaperOnly ?? this.withWallpaperOnly,
      curatedOnly: curatedOnly ?? this.curatedOnly,
    );
  }
}

class ThemeStoreFilterNotifier extends Notifier<ThemeStoreFilterState> {
  @override
  ThemeStoreFilterState build() => const ThemeStoreFilterState();

  void setQuery(String query) => state = state.copyWith(query: query);

  void setMode(AppThemeMode? mode) => state = mode == null
      ? state.copyWith(clearMode: true)
      : state.copyWith(mode: mode);

  void setWithWallpaperOnly(bool value) =>
      state = state.copyWith(withWallpaperOnly: value);

  void setCuratedOnly(bool value) => state = state.copyWith(curatedOnly: value);

  void clearAll() => state = const ThemeStoreFilterState();
}

final themeStoreFilterProvider =
    NotifierProvider<ThemeStoreFilterNotifier, ThemeStoreFilterState>(
      ThemeStoreFilterNotifier.new,
    );

final themeStoreInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

class CommunityThemesNotifier extends AsyncNotifier<List<CommunityThemeEntity>> {
  final Map<String, CommunityThemeEntity> _byCoord =
      <String, CommunityThemeEntity>{};
  StreamSubscription<CommunityThemeEntity>? _sub;
  Timer? _timeout;

  @override
  Future<List<CommunityThemeEntity>> build() {
    ref.onDispose(_cleanup);
    return _startListening();
  }

  Future<List<CommunityThemeEntity>> _startListening() {
    _cleanup();
    _byCoord.clear();

    final repo = ref.watch(themeStoreRepositoryProvider);
    final initialTimeout = ref.read(themeStoreInitialTimeoutProvider);
    final completer = Completer<List<CommunityThemeEntity>>();

    _timeout = Timer(initialTimeout, () {
      if (!completer.isCompleted) {
        completer.complete(_sortedSnapshot());
      }
    });

    _sub = repo.listenToCommunityThemes(limit: 80).listen(
      (theme) {
        final prev = _byCoord[theme.canonicalKey];
        if (prev == null || !theme.createdAt.isBefore(prev.createdAt)) {
          _byCoord[theme.canonicalKey] = theme;
        }
        final snapshot = _sortedSnapshot();
        if (!completer.isCompleted) {
          _timeout?.cancel();
          completer.complete(snapshot);
        } else {
          state = AsyncData(snapshot);
        }
      },
      onError: (Object error, StackTrace st) {
        _timeout?.cancel();
        if (!completer.isCompleted) {
          completer.completeError(error, st);
        } else if (_byCoord.isEmpty) {
          state = AsyncError(error, st);
        }
      },
      onDone: () {
        _timeout?.cancel();
        if (!completer.isCompleted) {
          completer.complete(_sortedSnapshot());
        }
      },
    );

    return completer.future;
  }

  List<CommunityThemeEntity> _sortedSnapshot() {
    final list = _byCoord.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List<CommunityThemeEntity>.unmodifiable(list);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_startListening);
  }

  void registerLocalTheme(CommunityThemeEntity theme) {
    _byCoord[theme.canonicalKey] = theme;
    state = AsyncData(_sortedSnapshot());
  }

  void _cleanup() {
    _timeout?.cancel();
    _timeout = null;
    _sub?.cancel();
    _sub = null;
  }
}

final communityThemesProvider = AsyncNotifierProvider.autoDispose<
  CommunityThemesNotifier,
  List<CommunityThemeEntity>
>(CommunityThemesNotifier.new);

final filteredCommunityThemesProvider =
    Provider.autoDispose<AsyncValue<List<CommunityThemeEntity>>>((ref) {
      final themesAsync = ref.watch(communityThemesProvider);
      final filter = ref.watch(themeStoreFilterProvider);
      final deletedIds = ref.watch(deletedEventIdsProvider);

      return themesAsync.whenData((themes) {
        final q = filter.query.trim().toLowerCase();
        return themes
            .where((t) {
              if (deletedIds.contains(t.eventId.toLowerCase())) return false;
              if (filter.curatedOnly &&
                  !DaoStreamCurators.isOfficialCurator(t.authorPubKey)) {
                return false;
              }
              if (filter.mode != null && t.config.mode != filter.mode) {
                return false;
              }
              if (filter.withWallpaperOnly && !t.config.hasWallpaper) {
                return false;
              }
              if (q.isNotEmpty) {
                final hay = [
                  t.name,
                  t.description,
                  t.config.iconPack.label,
                  t.config.mode.label,
                  ...t.tags,
                ].join(' ').toLowerCase();
                if (!hay.contains(q)) return false;
              }
              return true;
            })
            .toList(growable: false);
      });
    });

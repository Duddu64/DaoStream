import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/app_preferences_store.dart';
import '../../data/datasources/cache_persistence.dart';
import '../theme/app_theme.dart';
import '../theme/reader_settings.dart';
import '../theme/theme_factory.dart';

final appPreferencesPersistenceProvider = Provider<ICachePersistence>(
  (ref) => createDefaultCachePersistence(fileName: 'daostream_prefs_v1.json'),
);

final appPreferencesStoreProvider = Provider<AppPreferencesStore>(
  (ref) => AppPreferencesStore(
    persistence: ref.read(appPreferencesPersistenceProvider),
  ),
);

class AppPreferencesController extends Notifier<AppPreferencesData> {
  bool _hydrated = false;

  @override
  AppPreferencesData build() => const AppPreferencesData();

  Future<void> hydrate() async {
    if (_hydrated) return;
    _hydrated = true;
    final loaded = await ref.read(appPreferencesStoreProvider).load();
    state = loaded;
  }

  AppThemeMode get themeMode {
    for (final mode in AppThemeMode.values) {
      if (mode.name == state.themeModeName) return mode;
    }
    return AppThemeMode.dark;
  }

  Future<void> setThemeMode(AppThemeMode mode) => _update(
    state.copyWith(
      themeModeName: mode.name,
      themeConfig: state.themeConfig.copyWith(mode: mode),
    ),
  );

  Future<void> setThemeConfig(DaoThemeConfig config) => _update(
    state.copyWith(
      themeModeName: config.mode.name,
      themeConfig: config,
    ),
  );

  Future<void> setIncludeNsfw(bool value) =>
      _update(state.copyWith(includeNsfw: value));

  Future<void> setReaderAmoledBackground(bool value) =>
      _update(state.copyWith(readerAmoledBackground: value));

  Future<void> setReaderNightDimOpacity(double value) =>
      _update(state.copyWith(readerNightDimOpacity: value));

  Future<void> setPreferredReaderMode(String? mode) => _update(
    mode == null
        ? state.copyWith(clearPreferredReaderMode: true)
        : state.copyWith(preferredReaderMode: mode),
  );

  Future<void> setReaderTapZoneMode(String mode) =>
      _update(state.copyWith(readerTapZoneMode: mode));

  Future<void> setReaderExtra(ReaderExtraPreferences extra) =>
      _update(state.copyWith(readerExtra: extra));

  Future<void> setLocaleCode(String? localeCode) => _update(
    localeCode == null || localeCode.trim().isEmpty
        ? state.copyWith(clearLocaleCode: true)
        : state.copyWith(localeCode: localeCode.trim()),
  );

  Future<void> setChapterNotificationsEnabled(bool enabled) =>
      _update(state.copyWith(chapterNotificationsEnabled: enabled));

  Future<void> setChapterSourceEnabled(String sourceId, bool enabled) {
    final norm = sourceId.trim().toLowerCase();
    if (norm.isEmpty) return Future<void>.value();
    final next = <String>{...state.disabledSourceIds};
    if (enabled) {
      next.remove(norm);
    } else {
      next.add(norm);
    }
    return _update(state.copyWith(disabledSourceIds: next));
  }

  Future<void> _update(AppPreferencesData next) async {
    if (next == state) return;
    state = next;
    await ref.read(appPreferencesStoreProvider).save(next);
  }
}

final appPreferencesProvider =
    NotifierProvider<AppPreferencesController, AppPreferencesData>(
      AppPreferencesController.new,
    );

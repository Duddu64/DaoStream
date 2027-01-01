import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/app_preferences_store.dart';
import '../../data/datasources/cache_persistence.dart';
import '../../domain/entities/legal_policy.dart';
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

  bool get isHydrated => _hydrated;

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

  Future<void> acceptLegalPolicies({String? version}) => _update(
    state.copyWith(
      acceptedLegalVersion: version ?? LegalPolicies.currentVersion,
      acceptedLegalAt: DateTime.now().toUtc(),
    ),
  );

  Future<void> confirmAge18PlusAndEnableNsfw() =>
      _update(state.copyWith(ageVerified18Plus: true, includeNsfw: true));

  Future<void> addMutedWord(String word) {
    final norm = word.trim().toLowerCase();
    if (norm.isEmpty || state.mutedWords.contains(norm)) {
      return Future<void>.value();
    }
    return _update(state.copyWith(mutedWords: <String>{...state.mutedWords, norm}));
  }

  Future<void> removeMutedWord(String word) {
    final norm = word.trim().toLowerCase();
    if (!state.mutedWords.contains(norm)) return Future<void>.value();
    final next = <String>{...state.mutedWords}..remove(norm);
    return _update(state.copyWith(mutedWords: next));
  }

  Future<void> setVideoAutoplayMode(String mode) {
    if (!const {'wifi', 'always', 'off'}.contains(mode)) {
      return Future<void>.value();
    }
    return _update(state.copyWith(videoAutoplayMode: mode));
  }

  Future<void> setAutoDownloadNewChapters(bool enabled) =>
      _update(state.copyWith(autoDownloadNewChapters: enabled));

  Future<void> setAutoDownloadWifiOnly(bool wifiOnly) =>
      _update(state.copyWith(autoDownloadWifiOnly: wifiOnly));

  Future<void> setAutoDeleteReadDownloads(bool enabled) =>
      _update(state.copyWith(autoDeleteReadDownloads: enabled));

  /// Restaura preferências (tema Theme Factory, leitor, downloads e palavras silenciadas)
  /// a partir de um backup `.json`. Em modo mesclar (`replace = false`), une palavras
  /// silenciadas e preserva aceite legal já realizado.
  Future<void> restoreFromBackup(
    AppPreferencesData incoming, {
    bool replace = false,
  }) {
    if (replace) {
      final keptLegalVersion =
          incoming.acceptedLegalVersion ?? state.acceptedLegalVersion;
      final keptLegalAt = incoming.acceptedLegalAt ?? state.acceptedLegalAt;
      return _update(
        incoming.copyWith(
          acceptedLegalVersion: keptLegalVersion,
          acceptedLegalAt: keptLegalAt,
        ),
      );
    }

    final mergedMuted = <String>{...state.mutedWords, ...incoming.mutedWords};
    final keptLegalVersion =
        state.acceptedLegalVersion ?? incoming.acceptedLegalVersion;
    final keptLegalAt = state.acceptedLegalAt ?? incoming.acceptedLegalAt;
    return _update(
      incoming.copyWith(
        mutedWords: mergedMuted,
        acceptedLegalVersion: keptLegalVersion,
        acceptedLegalAt: keptLegalAt,
        ageVerified18Plus: state.ageVerified18Plus || incoming.ageVerified18Plus,
      ),
    );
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

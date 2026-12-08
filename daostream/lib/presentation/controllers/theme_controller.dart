import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../theme/theme_factory.dart';
import 'preferences_controller.dart';

class ThemeModeNotifier extends Notifier<AppThemeMode> {
  @override
  AppThemeMode build() {
    final prefs = ref.watch(appPreferencesProvider);
    return prefs.themeConfig.mode;
  }

  void setThemeMode(AppThemeMode mode) {
    state = mode;
    unawaited(ref.read(appPreferencesProvider.notifier).setThemeMode(mode));
  }
}

final appThemeModeProvider =
    NotifierProvider<ThemeModeNotifier, AppThemeMode>(ThemeModeNotifier.new);

class ThemeFactoryNotifier extends Notifier<DaoThemeConfig> {
  @override
  DaoThemeConfig build() {
    return ref.watch(appPreferencesProvider.select((p) => p.themeConfig));
  }

  Future<void> applyPreset(DaoThemePreset preset) =>
      setConfig(preset.config);

  Future<void> setConfig(DaoThemeConfig config) {
    state = config;
    return ref.read(appPreferencesProvider.notifier).setThemeConfig(config);
  }

  Future<void> setMode(AppThemeMode mode) =>
      setConfig(state.copyWith(mode: mode, presetId: 'custom'));

  Future<void> setPrimaryColor(int colorValue) => setConfig(
    state.copyWith(primaryColorValue: colorValue, presetId: 'custom'),
  );

  Future<void> setSecondaryColor(int colorValue) => setConfig(
    state.copyWith(secondaryColorValue: colorValue, presetId: 'custom'),
  );

  Future<void> setIconPack(DaoIconPack pack) =>
      setConfig(state.copyWith(iconPack: pack, presetId: 'custom'));

  Future<void> setWallpaper({
    required WallpaperSourceType type,
    String? value,
  }) => setConfig(
    state.copyWith(
      wallpaperType: type,
      wallpaperValue: value,
      clearWallpaperValue: type == WallpaperSourceType.none || value == null,
      presetId: 'custom',
    ),
  );

  Future<void> setWallpaperDim(double dim) =>
      setConfig(state.copyWith(wallpaperDim: dim, presetId: 'custom'));

  Future<void> setSurfaceOpacity(double opacity) =>
      setConfig(state.copyWith(surfaceOpacity: opacity, presetId: 'custom'));
}

final daoThemeConfigProvider =
    NotifierProvider<ThemeFactoryNotifier, DaoThemeConfig>(
      ThemeFactoryNotifier.new,
    );

final daoIconsProvider = Provider<DaoAppIcons>(
  (ref) => ref.watch(daoThemeConfigProvider.select((c) => c.icons)),
);

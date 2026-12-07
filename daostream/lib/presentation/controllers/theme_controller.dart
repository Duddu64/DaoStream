import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import 'preferences_controller.dart';

class ThemeModeNotifier extends Notifier<AppThemeMode> {
  @override
  AppThemeMode build() {
    final prefs = ref.watch(appPreferencesProvider);
    for (final mode in AppThemeMode.values) {
      if (mode.name == prefs.themeModeName) return mode;
    }
    return AppThemeMode.dark;
  }

  void setThemeMode(AppThemeMode mode) {
    state = mode;
    unawaited(ref.read(appPreferencesProvider.notifier).setThemeMode(mode));
  }
}

final appThemeModeProvider =
    NotifierProvider<ThemeModeNotifier, AppThemeMode>(ThemeModeNotifier.new);

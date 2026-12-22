import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/performance/image_memory_tuning.dart';
import 'core/providers/network.dart';
import 'l10n/l10n.dart';
import 'presentation/controllers/auth_controller.dart';
import 'presentation/controllers/library_controller.dart';
import 'presentation/controllers/monetization_controller.dart';
import 'presentation/controllers/offline_download_controller.dart';
import 'presentation/controllers/post_bookmarks_controller.dart';
import 'presentation/controllers/preferences_controller.dart';
import 'presentation/controllers/theme_controller.dart';
import 'presentation/screens/app_shell.dart';
import 'presentation/theme/app_theme.dart';
import 'presentation/widgets/theme_wallpaper_backdrop.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.fromEnvironment();
  ImageMemoryTuning.applyGlobalLimits(config);
  runApp(const ProviderScope(child: MainApp()));
}

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key});

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> {
  @override
  void initState() {
    super.initState();
    // Hidrata preferências, cache de eventos e biblioteca local de forma não bloqueante.
    unawaited(ref.read(appPreferencesProvider.notifier).hydrate());
    unawaited(ref.read(persistentLocalEventStoreProvider).hydrate());
    unawaited(ref.read(libraryControllerProvider.notifier).hydrateFromLocal());
    unawaited(ref.read(offlineDownloadControllerProvider.notifier).hydrate());
    unawaited(ref.read(postBookmarksProvider.notifier).hydrate());
    unawaited(ref.read(monetizationControllerProvider.notifier).syncSession());
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AuthSessionState>>(authControllerProvider, (
      previous,
      next,
    ) {
      if (!next.hasValue) return;
      final prevPk = previous?.value?.pubKeyHex;
      final nextPk = next.value?.pubKeyHex;
      if (prevPk != nextPk) {
        unawaited(
          ref.read(monetizationControllerProvider.notifier).syncSession(),
        );
      }
    });

    final themeConfig = ref.watch(daoThemeConfigProvider);
    final localeCode = ref.watch(
      appPreferencesProvider.select((p) => p.localeCode),
    );

    final flutterMode = switch (themeConfig.mode) {
      AppThemeMode.system => ThemeMode.system,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark || AppThemeMode.amoled => ThemeMode.dark,
    };

    return MaterialApp(
      title: 'DaoStream',
      debugShowCheckedModeBanner: false,
      locale: localeCode != null ? Locale(localeCode) : null,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: themeConfig.buildThemeData(brightness: Brightness.light),
      darkTheme: themeConfig.buildThemeData(brightness: Brightness.dark),
      themeMode: flutterMode,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        return ThemeWallpaperBackdrop(child: child);
      },
      home: const AppShell(),
    );
  }
}

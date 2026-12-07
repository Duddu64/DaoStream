import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/performance/image_memory_tuning.dart';
import 'core/providers/network.dart';
import 'presentation/controllers/library_controller.dart';
import 'presentation/controllers/preferences_controller.dart';
import 'presentation/controllers/theme_controller.dart';
import 'presentation/screens/app_shell.dart';
import 'presentation/theme/app_theme.dart';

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
  }

  @override
  Widget build(BuildContext context) {
    final appThemeMode = ref.watch(appThemeModeProvider);

    final (ThemeMode flutterMode, ThemeData darkTheme) = switch (appThemeMode) {
      AppThemeMode.system => (ThemeMode.system, AppTheme.dark()),
      AppThemeMode.light => (ThemeMode.light, AppTheme.dark()),
      AppThemeMode.dark => (ThemeMode.dark, AppTheme.dark()),
      AppThemeMode.amoled => (ThemeMode.dark, AppTheme.amoled()),
    };

    return MaterialApp(
      title: 'DaoStream',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: darkTheme,
      themeMode: flutterMode,
      home: const AppShell(),
    );
  }
}

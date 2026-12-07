import 'package:flutter/material.dart';

enum AppThemeMode {
  system('Sistema'),
  light('Claro'),
  dark('Escuro'),
  amoled('AMOLED (Leitura noturna)');

  final String label;
  const AppThemeMode(this.label);
}

/// Design System do DaoStream — **Minimalista Clean (Grafite & Azul-Ciano)**.
///
/// Estética neutra, técnica e discreta pensada para longas sessões de leitura
/// de mangá/manhwa/manhua e navegação social sem ruído visual.
abstract final class AppTheme {
  static const Color cyanLight = Color(0xFF0284C7);
  static const Color cyanDark = Color(0xFF38BDF8);
  static const Color cyanAccent = Color(0xFF0EA5E9);

  static ThemeData light() {
    final base = ColorScheme.fromSeed(
      seedColor: cyanLight,
      brightness: Brightness.light,
    );
    final scheme = base.copyWith(
      primary: cyanLight,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFE0F2FE),
      onPrimaryContainer: const Color(0xFF0C4A6E),
      secondary: const Color(0xFF475569),
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFE2E8F0),
      onSecondaryContainer: const Color(0xFF1E293B),
      surface: const Color(0xFFF7F8FA),
      onSurface: const Color(0xFF0F172A),
      onSurfaceVariant: const Color(0xFF475569),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Colors.white,
      surfaceContainer: const Color(0xFFF1F4F8),
      surfaceContainerHigh: const Color(0xFFE8EDF3),
      surfaceContainerHighest: const Color(0xFFDDE4EE),
      outline: const Color(0xFF94A3B8),
      outlineVariant: const Color(0xFFD8E0EA),
    );
    return _baseTheme(scheme).copyWith(
      scaffoldBackgroundColor: const Color(0xFFF7F8FA),
    );
  }

  static ThemeData dark() {
    final base = ColorScheme.fromSeed(
      seedColor: cyanAccent,
      brightness: Brightness.dark,
    );
    final scheme = base.copyWith(
      primary: cyanDark,
      onPrimary: const Color(0xFF082F49),
      primaryContainer: const Color(0xFF0C354D),
      onPrimaryContainer: const Color(0xFFBAE6FD),
      secondary: const Color(0xFF94A3B8),
      onSecondary: const Color(0xFF0F172A),
      secondaryContainer: const Color(0xFF1E2530),
      onSecondaryContainer: const Color(0xFFCBD5E1),
      surface: const Color(0xFF0F1115),
      onSurface: const Color(0xFFF1F5F9),
      onSurfaceVariant: const Color(0xFF94A3B8),
      surfaceContainerLowest: const Color(0xFF0A0C0F),
      surfaceContainerLow: const Color(0xFF15181F),
      surfaceContainer: const Color(0xFF1A1F28),
      surfaceContainerHigh: const Color(0xFF212733),
      surfaceContainerHighest: const Color(0xFF29303E),
      outline: const Color(0xFF475569),
      outlineVariant: const Color(0xFF28303D),
    );
    return _baseTheme(scheme).copyWith(
      scaffoldBackgroundColor: const Color(0xFF0F1115),
    );
  }

  static ThemeData amoled() {
    final base = ColorScheme.fromSeed(
      seedColor: cyanAccent,
      brightness: Brightness.dark,
    );
    final scheme = base.copyWith(
      primary: cyanDark,
      onPrimary: const Color(0xFF082F49),
      primaryContainer: const Color(0xFF0B2B3F),
      onPrimaryContainer: const Color(0xFFBAE6FD),
      secondary: const Color(0xFF94A3B8),
      onSecondary: Colors.black,
      secondaryContainer: const Color(0xFF14181F),
      onSecondaryContainer: const Color(0xFFCBD5E1),
      surface: Colors.black,
      onSurface: const Color(0xFFF1F5F9),
      onSurfaceVariant: const Color(0xFF94A3B8),
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF090B0E),
      surfaceContainer: const Color(0xFF101319),
      surfaceContainerHigh: const Color(0xFF171B23),
      surfaceContainerHighest: const Color(0xFF1F2530),
      outline: const Color(0xFF3F4B5C),
      outlineVariant: const Color(0xFF1F2530),
    );
    return _baseTheme(scheme).copyWith(
      scaffoldBackgroundColor: Colors.black,
      canvasColor: Colors.black,
    );
  }

  static ThemeData _baseTheme(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: isDark ? 0.7 : 0.85),
          ),
        ),
        margin: EdgeInsets.zero,
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: scheme.primary,
        labelColor: scheme.primary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        dividerColor: scheme.outlineVariant.withValues(alpha: 0.5),
        labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        unselectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 13,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.14),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.14),
        selectedIconTheme: IconThemeData(color: scheme.primary),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          color: scheme.primary,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
          fontSize: 12,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainer.withValues(alpha: isDark ? 0.8 : 0.9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.55),
        thickness: 1,
      ),
    );
  }
}

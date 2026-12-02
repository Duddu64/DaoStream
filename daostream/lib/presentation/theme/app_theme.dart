import 'package:flutter/material.dart';

enum AppThemeMode {
  system('Sistema'),
  light('Claro'),
  dark('Escuro'),
  amoled('AMOLED (Leitura noturna)');

  final String label;
  const AppThemeMode(this.label);
}

/// Design System do DaoStream (Material 3) com modo AMOLED true-black
/// para conforto visual em sessões longas de leitura de mangá/manhwa/manhua.
abstract final class AppTheme {
  static const Color _brandSeed = Color(0xFF2B6CB0);
  static const Color _accentSeed = Color(0xFF0F766E);

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandSeed,
      secondary: _accentSeed,
      brightness: Brightness.light,
    );
    return _baseTheme(scheme);
  }

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandSeed,
      secondary: _accentSeed,
      brightness: Brightness.dark,
    );
    return _baseTheme(scheme);
  }

  static ThemeData amoled() {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: _brandSeed,
      secondary: _accentSeed,
      brightness: Brightness.dark,
    );
    final scheme = baseScheme.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF0A0A0D),
      surfaceContainer: const Color(0xFF111116),
      surfaceContainerHigh: const Color(0xFF18181F),
      surfaceContainerHighest: const Color(0xFF202029),
    );
    return _baseTheme(scheme).copyWith(
      scaffoldBackgroundColor: Colors.black,
      canvasColor: Colors.black,
    );
  }

  static ThemeData _baseTheme(ColorScheme scheme) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        margin: EdgeInsets.zero,
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
    );
  }
}

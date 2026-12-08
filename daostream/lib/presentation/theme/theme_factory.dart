import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/nostr/nostr_parsers.dart';
import 'app_theme.dart';

/// Pacotes de ícones leves (baseados em glyphs vetoriais nativos, 0 KB extra no APK).
enum DaoIconPack {
  clean('Clean Minimal', 'Traços finos e técnicos'),
  rounded('Rounded Soft', 'Cantos arredondados suaves'),
  sharp('Editorial Sharp', 'Geometria reta estilo mangá'),
  arcane('Arcane Spirit', 'Ícones estilizados de fantasia');

  final String label;
  final String description;
  const DaoIconPack(this.label, this.description);

  static DaoIconPack fromName(String? raw) {
    if (raw != null) {
      for (final p in DaoIconPack.values) {
        if (p.name == raw) return p;
      }
    }
    return DaoIconPack.clean;
  }
}

enum WallpaperSourceType {
  none,
  asset,
  file,
  network,
  gradient;

  static WallpaperSourceType fromName(String? raw) {
    if (raw != null) {
      for (final t in WallpaperSourceType.values) {
        if (t.name == raw) return t;
      }
    }
    return WallpaperSourceType.none;
  }
}

/// Conjunto completo de ícones resolvido a partir do [DaoIconPack] ativo.
class DaoAppIcons {
  final DaoIconPack pack;

  const DaoAppIcons(this.pack);

  IconData get home => switch (pack) {
    DaoIconPack.clean => Icons.home_outlined,
    DaoIconPack.rounded => Icons.home_rounded,
    DaoIconPack.sharp => Icons.home_sharp,
    DaoIconPack.arcane => Icons.auto_awesome_outlined,
  };

  IconData get homeSelected => switch (pack) {
    DaoIconPack.clean => Icons.home,
    DaoIconPack.rounded => Icons.home_rounded,
    DaoIconPack.sharp => Icons.home_sharp,
    DaoIconPack.arcane => Icons.auto_awesome,
  };

  IconData get explore => switch (pack) {
    DaoIconPack.clean => Icons.search,
    DaoIconPack.rounded => Icons.explore_rounded,
    DaoIconPack.sharp => Icons.grid_view_sharp,
    DaoIconPack.arcane => Icons.flare_outlined,
  };

  IconData get exploreSelected => switch (pack) {
    DaoIconPack.clean => Icons.search_rounded,
    DaoIconPack.rounded => Icons.explore,
    DaoIconPack.sharp => Icons.grid_view_sharp,
    DaoIconPack.arcane => Icons.flare,
  };

  IconData get create => switch (pack) {
    DaoIconPack.clean => Icons.add_box_outlined,
    DaoIconPack.rounded => Icons.add_circle_outline_rounded,
    DaoIconPack.sharp => Icons.add_box_sharp,
    DaoIconPack.arcane => Icons.auto_fix_high_outlined,
  };

  IconData get library => switch (pack) {
    DaoIconPack.clean => Icons.bookmark_border,
    DaoIconPack.rounded => Icons.collections_bookmark_rounded,
    DaoIconPack.sharp => Icons.bookmarks_sharp,
    DaoIconPack.arcane => Icons.menu_book_outlined,
  };

  IconData get librarySelected => switch (pack) {
    DaoIconPack.clean => Icons.bookmark,
    DaoIconPack.rounded => Icons.collections_bookmark,
    DaoIconPack.sharp => Icons.bookmarks_sharp,
    DaoIconPack.arcane => Icons.menu_book,
  };

  IconData get profile => switch (pack) {
    DaoIconPack.clean => Icons.person_outline,
    DaoIconPack.rounded => Icons.account_circle_outlined,
    DaoIconPack.sharp => Icons.person_sharp,
    DaoIconPack.arcane => Icons.shield_outlined,
  };

  IconData get profileSelected => switch (pack) {
    DaoIconPack.clean => Icons.person,
    DaoIconPack.rounded => Icons.account_circle_rounded,
    DaoIconPack.sharp => Icons.person_sharp,
    DaoIconPack.arcane => Icons.shield,
  };

  IconData get notifications => switch (pack) {
    DaoIconPack.clean => Icons.favorite_border,
    DaoIconPack.rounded => Icons.notifications_rounded,
    DaoIconPack.sharp => Icons.notifications_sharp,
    DaoIconPack.arcane => Icons.bolt_outlined,
  };

  IconData get messages => switch (pack) {
    DaoIconPack.clean => Icons.send_outlined,
    DaoIconPack.rounded => Icons.chat_bubble_outline_rounded,
    DaoIconPack.sharp => Icons.forum_sharp,
    DaoIconPack.arcane => Icons.mark_email_unread_outlined,
  };

  IconData get like => switch (pack) {
    DaoIconPack.clean => Icons.favorite_border,
    DaoIconPack.rounded => Icons.favorite_outline_rounded,
    DaoIconPack.sharp => Icons.favorite_border_sharp,
    DaoIconPack.arcane => Icons.local_fire_department_outlined,
  };

  IconData get likeFilled => switch (pack) {
    DaoIconPack.clean => Icons.favorite,
    DaoIconPack.rounded => Icons.favorite_rounded,
    DaoIconPack.sharp => Icons.favorite_sharp,
    DaoIconPack.arcane => Icons.local_fire_department,
  };

  IconData get comment => switch (pack) {
    DaoIconPack.clean => Icons.mode_comment_outlined,
    DaoIconPack.rounded => Icons.chat_bubble_outline_rounded,
    DaoIconPack.sharp => Icons.comment_sharp,
    DaoIconPack.arcane => Icons.forum_outlined,
  };

  IconData get repost => switch (pack) {
    DaoIconPack.clean => Icons.repeat,
    DaoIconPack.rounded => Icons.repeat_rounded,
    DaoIconPack.sharp => Icons.repeat_sharp,
    DaoIconPack.arcane => Icons.sync_rounded,
  };

  IconData get zap => switch (pack) {
    DaoIconPack.clean => Icons.bolt,
    DaoIconPack.rounded => Icons.bolt_rounded,
    DaoIconPack.sharp => Icons.bolt_sharp,
    DaoIconPack.arcane => Icons.electric_bolt,
  };

  IconData get settings => switch (pack) {
    DaoIconPack.clean => Icons.tune,
    DaoIconPack.rounded => Icons.settings_rounded,
    DaoIconPack.sharp => Icons.settings_sharp,
    DaoIconPack.arcane => Icons.hexagon_outlined,
  };

  IconData get themeFactory => switch (pack) {
    DaoIconPack.clean => Icons.palette_outlined,
    DaoIconPack.rounded => Icons.color_lens_rounded,
    DaoIconPack.sharp => Icons.style_sharp,
    DaoIconPack.arcane => Icons.auto_awesome_mosaic_outlined,
  };
}

/// Gradientes leves integrados para plano de fundo sem custo de decodificação de imagem.
class WallpaperGradientPreset {
  final String id;
  final String name;
  final List<Color> colors;

  const WallpaperGradientPreset({
    required this.id,
    required this.name,
    required this.colors,
  });
}

abstract final class DaoWallpaperGradients {
  static const List<WallpaperGradientPreset> all = [
    WallpaperGradientPreset(
      id: 'midnight_cyan',
      name: 'Midnight Cyan',
      colors: [Color(0xFF0A1220), Color(0xFF0F1B2D), Color(0xFF0B0E14)],
    ),
    WallpaperGradientPreset(
      id: 'phantom_nebula',
      name: 'Phantom Nebula',
      colors: [Color(0xFF170D29), Color(0xFF23113A), Color(0xFF0B0912)],
    ),
    WallpaperGradientPreset(
      id: 'jade_mist',
      name: 'Jade Xianxia',
      colors: [Color(0xFF071D1A), Color(0xFF0F2C27), Color(0xFF0A0F12)],
    ),
    WallpaperGradientPreset(
      id: 'crimson_dusk',
      name: 'Crimson Dusk',
      colors: [Color(0xFF260D16), Color(0xFF1B0F1A), Color(0xFF0B0C10)],
    ),
  ];

  static WallpaperGradientPreset? byId(String? id) {
    if (id == null) return null;
    for (final g in all) {
      if (g.id == id) return g;
    }
    return null;
  }
}

/// Configuração completa do **Theme Factory** (serializável em JSON para
/// persistência local e futura loja/compartilhamento de temas na rede NOSTR).
class DaoThemeConfig {
  final String presetId;
  final AppThemeMode mode;
  final int primaryColorValue;
  final int secondaryColorValue;
  final DaoIconPack iconPack;
  final WallpaperSourceType wallpaperType;
  final String? wallpaperValue;
  final double wallpaperDim; // 0.25 .. 0.90
  final double surfaceOpacity; // 0.55 .. 1.00

  const DaoThemeConfig({
    this.presetId = 'clean_graphite',
    this.mode = AppThemeMode.dark,
    this.primaryColorValue = 0xFF38BDF8,
    this.secondaryColorValue = 0xFF0EA5E9,
    this.iconPack = DaoIconPack.clean,
    this.wallpaperType = WallpaperSourceType.none,
    this.wallpaperValue,
    this.wallpaperDim = 0.62,
    this.surfaceOpacity = 0.86,
  });

  Color get primaryColor => Color(primaryColorValue);
  Color get secondaryColor => Color(secondaryColorValue);
  DaoAppIcons get icons => DaoAppIcons(iconPack);

  bool get hasWallpaper =>
      wallpaperType != WallpaperSourceType.none &&
      wallpaperValue != null &&
      wallpaperValue!.trim().isNotEmpty;

  DaoThemeConfig copyWith({
    String? presetId,
    AppThemeMode? mode,
    int? primaryColorValue,
    int? secondaryColorValue,
    DaoIconPack? iconPack,
    WallpaperSourceType? wallpaperType,
    String? wallpaperValue,
    bool clearWallpaperValue = false,
    double? wallpaperDim,
    double? surfaceOpacity,
  }) {
    return DaoThemeConfig(
      presetId: presetId ?? this.presetId,
      mode: mode ?? this.mode,
      primaryColorValue: primaryColorValue ?? this.primaryColorValue,
      secondaryColorValue: secondaryColorValue ?? this.secondaryColorValue,
      iconPack: iconPack ?? this.iconPack,
      wallpaperType: wallpaperType ?? this.wallpaperType,
      wallpaperValue: clearWallpaperValue
          ? null
          : (wallpaperValue ?? this.wallpaperValue),
      wallpaperDim: (wallpaperDim ?? this.wallpaperDim).clamp(0.25, 0.90),
      surfaceOpacity: (surfaceOpacity ?? this.surfaceOpacity).clamp(0.55, 1.0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'v': 1,
    'presetId': presetId,
    'mode': mode.name,
    'primaryColorValue': primaryColorValue,
    'secondaryColorValue': secondaryColorValue,
    'iconPack': iconPack.name,
    'wallpaperType': wallpaperType.name,
    'wallpaperValue': ?wallpaperValue,
    'wallpaperDim': wallpaperDim,
    'surfaceOpacity': surfaceOpacity,
  };

  String toEncodedJson() => jsonEncode(toJson());

  static DaoThemeConfig fromJson(
    Map<String, dynamic> json, {
    String? fallbackThemeModeName,
  }) {
    AppThemeMode parseMode(String? name) {
      if (name != null) {
        for (final m in AppThemeMode.values) {
          if (m.name == name) return m;
        }
      }
      return AppThemeMode.dark;
    }

    final wpType = WallpaperSourceType.fromName(
      json['wallpaperType'] as String?,
    );
    var wpValue = json['wallpaperValue'] as String?;
    if (wpType == WallpaperSourceType.network) {
      wpValue = NostrUrlValidator.sanitizeHttpsUrl(wpValue);
    }

    return DaoThemeConfig(
      presetId: json['presetId'] is String
          ? json['presetId'] as String
          : 'clean_graphite',
      mode: parseMode(
        (json['mode'] as String?) ?? fallbackThemeModeName,
      ),
      primaryColorValue: (json['primaryColorValue'] as num?)?.toInt() ??
          0xFF38BDF8,
      secondaryColorValue: (json['secondaryColorValue'] as num?)?.toInt() ??
          0xFF0EA5E9,
      iconPack: DaoIconPack.fromName(json['iconPack'] as String?),
      wallpaperType: wpValue == null || wpValue.trim().isEmpty
          ? WallpaperSourceType.none
          : wpType,
      wallpaperValue: wpValue,
      wallpaperDim: ((json['wallpaperDim'] as num?)?.toDouble() ?? 0.62)
          .clamp(0.25, 0.90),
      surfaceOpacity: ((json['surfaceOpacity'] as num?)?.toDouble() ?? 0.86)
          .clamp(0.55, 1.0),
    );
  }

  static DaoThemeConfig? tryFromEncodedJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// Constrói o [ThemeData] Material 3 respeitando modo, cor primária/secundária
  /// e transparência otimizada quando há plano de fundo ativo.
  ThemeData buildThemeData({required Brightness brightness}) {
    final isAmoled = mode == AppThemeMode.amoled;
    final isDark = brightness == Brightness.dark || isAmoled;

    final primary = primaryColor;
    final secondary = secondaryColor;
    final onPrimary =
        ThemeData.estimateBrightnessForColor(primary) == Brightness.dark
        ? Colors.white
        : const Color(0xFF081420);
    final onSecondary =
        ThemeData.estimateBrightnessForColor(secondary) == Brightness.dark
        ? Colors.white
        : const Color(0xFF0F172A);

    final base = isAmoled
        ? AppTheme.amoled()
        : (isDark ? AppTheme.dark() : AppTheme.light());

    final primaryContainer = Color.alphaBlend(
      primary.withValues(alpha: isDark ? 0.24 : 0.16),
      base.colorScheme.surfaceContainer,
    );
    final secondaryContainer = Color.alphaBlend(
      secondary.withValues(alpha: isDark ? 0.22 : 0.14),
      base.colorScheme.surfaceContainer,
    );

    final scheme = base.colorScheme.copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primaryContainer,
      onPrimaryContainer: isDark ? Colors.white : const Color(0xFF0F172A),
      secondary: secondary,
      onSecondary: onSecondary,
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: isDark ? Colors.white : const Color(0xFF0F172A),
    );

    final cardAlpha = hasWallpaper ? surfaceOpacity : 1.0;
    final barAlpha = hasWallpaper
        ? (surfaceOpacity + 0.08).clamp(0.75, 0.96)
        : 1.0;

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: hasWallpaper
          ? Colors.transparent
          : base.scaffoldBackgroundColor,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: scheme.surface.withValues(alpha: barAlpha),
        foregroundColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: base.cardTheme.copyWith(
        color: scheme.surfaceContainerLow.withValues(alpha: cardAlpha),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: hasWallpaper
                ? primary.withValues(alpha: 0.22)
                : scheme.outlineVariant.withValues(alpha: isDark ? 0.7 : 0.85),
          ),
        ),
      ),
      tabBarTheme: base.tabBarTheme.copyWith(
        indicatorColor: primary,
        labelColor: primary,
      ),
      navigationBarTheme: base.navigationBarTheme.copyWith(
        backgroundColor: scheme.surfaceContainerLow.withValues(alpha: barAlpha),
        indicatorColor: primary.withValues(alpha: isDark ? 0.22 : 0.16),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? primary : scheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: base.navigationRailTheme.copyWith(
        backgroundColor: scheme.surfaceContainerLow.withValues(alpha: barAlpha),
        indicatorColor: primary.withValues(alpha: isDark ? 0.22 : 0.16),
        selectedIconTheme: IconThemeData(color: primary),
        selectedLabelTextStyle: TextStyle(
          color: primary,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: onPrimary,
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        fillColor: scheme.surfaceContainer.withValues(
          alpha: hasWallpaper ? surfaceOpacity : (isDark ? 0.8 : 0.9),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DaoThemeConfig &&
          presetId == other.presetId &&
          mode == other.mode &&
          primaryColorValue == other.primaryColorValue &&
          secondaryColorValue == other.secondaryColorValue &&
          iconPack == other.iconPack &&
          wallpaperType == other.wallpaperType &&
          wallpaperValue == other.wallpaperValue &&
          wallpaperDim == other.wallpaperDim &&
          surfaceOpacity == other.surfaceOpacity;

  @override
  int get hashCode => Object.hash(
    presetId,
    mode,
    primaryColorValue,
    secondaryColorValue,
    iconPack,
    wallpaperType,
    wallpaperValue,
    wallpaperDim,
    surfaceOpacity,
  );
}

class DaoThemePreset {
  final String id;
  final String name;
  final String subtitle;
  final String badge;
  final DaoThemeConfig config;

  const DaoThemePreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.badge,
    required this.config,
  });
}

/// Catálogo inicial da **Theme Factory** (presets prontos para aplicar em 1 toque).
abstract final class DaoThemePresets {
  static const String phantomGengarAsset =
      'assets/wallpapers/phantom_gengar.jpg';

  static const List<DaoThemePreset> all = [
    DaoThemePreset(
      id: 'clean_graphite',
      name: 'Clean Grafite',
      subtitle: 'Grafite neutro + Azul-Ciano',
      badge: 'Padrão',
      config: DaoThemeConfig(
        presetId: 'clean_graphite',
        mode: AppThemeMode.dark,
        primaryColorValue: 0xFF38BDF8,
        secondaryColorValue: 0xFF0EA5E9,
        iconPack: DaoIconPack.clean,
        wallpaperType: WallpaperSourceType.none,
      ),
    ),
    DaoThemePreset(
      id: 'phantom_spirit',
      name: 'Phantom Spirit',
      subtitle: 'Roxo espectral + Dourado + Arte Gengar',
      badge: 'Destaque',
      config: DaoThemeConfig(
        presetId: 'phantom_spirit',
        mode: AppThemeMode.dark,
        primaryColorValue: 0xFFA855F7,
        secondaryColorValue: 0xFFF59E0B,
        iconPack: DaoIconPack.arcane,
        wallpaperType: WallpaperSourceType.asset,
        wallpaperValue: phantomGengarAsset,
        wallpaperDim: 0.56,
        surfaceOpacity: 0.80,
      ),
    ),
    DaoThemePreset(
      id: 'jade_xianxia',
      name: 'Jade Xianxia',
      subtitle: 'Verde-Jade + Âmbar Imperial',
      badge: 'Manhua',
      config: DaoThemeConfig(
        presetId: 'jade_xianxia',
        mode: AppThemeMode.dark,
        primaryColorValue: 0xFF10B981,
        secondaryColorValue: 0xFFF59E0B,
        iconPack: DaoIconPack.sharp,
        wallpaperType: WallpaperSourceType.gradient,
        wallpaperValue: 'jade_mist',
        wallpaperDim: 0.45,
        surfaceOpacity: 0.86,
      ),
    ),
    DaoThemePreset(
      id: 'crimson_manga',
      name: 'Crimson Manga',
      subtitle: 'Carmesim + Ciano Neon',
      badge: 'Editorial',
      config: DaoThemeConfig(
        presetId: 'crimson_manga',
        mode: AppThemeMode.dark,
        primaryColorValue: 0xFFF43F5E,
        secondaryColorValue: 0xFF38BDF8,
        iconPack: DaoIconPack.rounded,
        wallpaperType: WallpaperSourceType.gradient,
        wallpaperValue: 'crimson_dusk',
        wallpaperDim: 0.45,
        surfaceOpacity: 0.86,
      ),
    ),
    DaoThemePreset(
      id: 'amoled_pure',
      name: 'AMOLED Pure',
      subtitle: 'Preto absoluto + Ciano técnico',
      badge: 'Bateria',
      config: DaoThemeConfig(
        presetId: 'amoled_pure',
        mode: AppThemeMode.amoled,
        primaryColorValue: 0xFF38BDF8,
        secondaryColorValue: 0xFF22D3EE,
        iconPack: DaoIconPack.clean,
        wallpaperType: WallpaperSourceType.none,
      ),
    ),
    DaoThemePreset(
      id: 'sakura_light',
      name: 'Sakura Light',
      subtitle: 'Claro limpo + Rosa & Índigo',
      badge: 'Claro',
      config: DaoThemeConfig(
        presetId: 'sakura_light',
        mode: AppThemeMode.light,
        primaryColorValue: 0xFFDB2777,
        secondaryColorValue: 0xFF4F46E5,
        iconPack: DaoIconPack.rounded,
        wallpaperType: WallpaperSourceType.none,
      ),
    ),
  ];

  static const List<Color> primarySwatches = [
    Color(0xFF38BDF8), // Cyan
    Color(0xFF0284C7), // Deep Sky
    Color(0xFFA855F7), // Phantom Violet
    Color(0xFF6366F1), // Indigo
    Color(0xFF10B981), // Jade Emerald
    Color(0xFFF43F5E), // Crimson Rose
    Color(0xFFF59E0B), // Imperial Gold
    Color(0xFFEC4899), // Sakura Pink
    Color(0xFF14B8A6), // Teal
    Color(0xFFE2E8F0), // Silver Minimal
  ];

  static const List<Color> secondarySwatches = [
    Color(0xFF0EA5E9), // Cyan Accent
    Color(0xFFF59E0B), // Gold
    Color(0xFFA855F7), // Violet
    Color(0xFF10B981), // Jade
    Color(0xFFF43F5E), // Coral/Crimson
    Color(0xFF38BDF8), // Ice Blue
    Color(0xFFEC4899), // Pink
    Color(0xFF6366F1), // Indigo
    Color(0xFF22D3EE), // Neon Aqua
    Color(0xFF94A3B8), // Slate
  ];
}

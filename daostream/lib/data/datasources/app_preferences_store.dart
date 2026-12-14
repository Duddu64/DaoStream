import 'dart:convert';

import '../../presentation/theme/reader_settings.dart';
import '../../presentation/theme/theme_factory.dart';
import 'cache_persistence.dart';

/// Preferências locais do usuário persistidas entre sessões do app.
class AppPreferencesData {
  final String themeModeName;
  final bool includeNsfw;
  final bool readerAmoledBackground;
  final double readerNightDimOpacity;
  final String? preferredReaderMode; // null = automático pela obra
  final String readerTapZoneMode; // 'standard' | 'inverted' | 'disabled'
  final String? localeCode; // null = sistema, 'pt' | 'en'
  final DaoThemeConfig themeConfig;
  final ReaderExtraPreferences readerExtra;

  const AppPreferencesData({
    this.themeModeName = 'dark',
    this.includeNsfw = false,
    this.readerAmoledBackground = true,
    this.readerNightDimOpacity = 0.0,
    this.preferredReaderMode,
    this.readerTapZoneMode = 'standard',
    this.localeCode,
    this.themeConfig = const DaoThemeConfig(),
    this.readerExtra = const ReaderExtraPreferences(),
  });

  AppPreferencesData copyWith({
    String? themeModeName,
    bool? includeNsfw,
    bool? readerAmoledBackground,
    double? readerNightDimOpacity,
    String? preferredReaderMode,
    bool clearPreferredReaderMode = false,
    String? readerTapZoneMode,
    String? localeCode,
    bool clearLocaleCode = false,
    DaoThemeConfig? themeConfig,
    ReaderExtraPreferences? readerExtra,
  }) {
    final nextThemeConfig = themeConfig ?? this.themeConfig;
    return AppPreferencesData(
      themeModeName: themeModeName ?? nextThemeConfig.mode.name,
      includeNsfw: includeNsfw ?? this.includeNsfw,
      readerAmoledBackground:
          readerAmoledBackground ?? this.readerAmoledBackground,
      readerNightDimOpacity:
          (readerNightDimOpacity ?? this.readerNightDimOpacity).clamp(0.0, 0.6),
      preferredReaderMode: clearPreferredReaderMode
          ? null
          : (preferredReaderMode ?? this.preferredReaderMode),
      readerTapZoneMode: readerTapZoneMode ?? this.readerTapZoneMode,
      localeCode: clearLocaleCode ? null : (localeCode ?? this.localeCode),
      themeConfig: nextThemeConfig,
      readerExtra: readerExtra ?? this.readerExtra,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'v': 4,
    'themeModeName': themeModeName,
    'includeNsfw': includeNsfw,
    'readerAmoledBackground': readerAmoledBackground,
    'readerNightDimOpacity': readerNightDimOpacity,
    'preferredReaderMode': ?preferredReaderMode,
    'readerTapZoneMode': readerTapZoneMode,
    'localeCode': ?localeCode,
    'themeConfig': themeConfig.toJson(),
    'readerExtra': readerExtra.toJson(),
  };

  static AppPreferencesData fromJson(Map<String, dynamic> json) {
    final dimRaw = json['readerNightDimOpacity'];
    final dim = dimRaw is num ? dimRaw.toDouble().clamp(0.0, 0.6) : 0.0;
    final readerMode = json['preferredReaderMode'];
    final tapZoneMode = json['readerTapZoneMode'];
    final rawLocale = json['localeCode'];
    final modeName = json['themeModeName'] is String
        ? json['themeModeName'] as String
        : 'dark';
    final rawTheme = json['themeConfig'];
    final parsedTheme = rawTheme is Map<String, dynamic>
        ? DaoThemeConfig.fromJson(rawTheme, fallbackThemeModeName: modeName)
        : DaoThemeConfig.fromJson(const {}, fallbackThemeModeName: modeName);
    final rawExtra = json['readerExtra'];
    final parsedExtra = rawExtra is Map<String, dynamic>
        ? ReaderExtraPreferences.fromJson(rawExtra)
        : const ReaderExtraPreferences();

    return AppPreferencesData(
      themeModeName: parsedTheme.mode.name,
      includeNsfw: json['includeNsfw'] == true,
      readerAmoledBackground: json['readerAmoledBackground'] != false,
      readerNightDimOpacity: dim,
      preferredReaderMode: readerMode is String && readerMode.isNotEmpty
          ? readerMode
          : null,
      readerTapZoneMode: tapZoneMode is String && tapZoneMode.isNotEmpty
          ? tapZoneMode
          : 'standard',
      localeCode: rawLocale is String && rawLocale.isNotEmpty
          ? rawLocale
          : null,
      themeConfig: parsedTheme,
      readerExtra: parsedExtra,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppPreferencesData &&
          themeModeName == other.themeModeName &&
          includeNsfw == other.includeNsfw &&
          readerAmoledBackground == other.readerAmoledBackground &&
          readerNightDimOpacity == other.readerNightDimOpacity &&
          preferredReaderMode == other.preferredReaderMode &&
          readerTapZoneMode == other.readerTapZoneMode &&
          localeCode == other.localeCode &&
          themeConfig == other.themeConfig &&
          readerExtra == other.readerExtra;

  @override
  int get hashCode => Object.hash(
    themeModeName,
    includeNsfw,
    readerAmoledBackground,
    readerNightDimOpacity,
    preferredReaderMode,
    readerTapZoneMode,
    localeCode,
    themeConfig,
    readerExtra,
  );
}

class AppPreferencesStore {
  final ICachePersistence _persistence;

  AppPreferencesStore({ICachePersistence? persistence})
    : _persistence =
          persistence ??
          createDefaultCachePersistence(fileName: 'daostream_prefs_v1.json');

  Future<AppPreferencesData> load() async {
    try {
      final raw = await _persistence.readSnapshot();
      if (raw == null || raw.trim().isEmpty) return const AppPreferencesData();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const AppPreferencesData();
      return AppPreferencesData.fromJson(decoded);
    } catch (_) {
      return const AppPreferencesData();
    }
  }

  Future<void> save(AppPreferencesData data) async {
    try {
      await _persistence.writeSnapshot(jsonEncode(data.toJson()));
    } catch (_) {
      // Falha silenciosa em ambientes restritos; estado permanece em memória.
    }
  }

  Future<void> clear() => _persistence.deleteSnapshot();
}

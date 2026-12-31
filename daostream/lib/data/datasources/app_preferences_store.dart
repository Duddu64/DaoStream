import 'dart:convert';

import '../../domain/entities/legal_policy.dart';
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
  final bool chapterNotificationsEnabled;
  final Set<String> disabledSourceIds;
  final String? acceptedLegalVersion;
  final DateTime? acceptedLegalAt;
  final bool ageVerified18Plus;
  final Set<String> mutedWords;
  final String videoAutoplayMode; // 'wifi' | 'always' | 'off'
  final bool autoDownloadNewChapters;
  final bool autoDownloadWifiOnly;
  final bool autoDeleteReadDownloads;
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
    this.chapterNotificationsEnabled = true,
    this.disabledSourceIds = const <String>{},
    this.acceptedLegalVersion,
    this.acceptedLegalAt,
    this.ageVerified18Plus = false,
    this.mutedWords = const <String>{},
    this.videoAutoplayMode = 'wifi',
    this.autoDownloadNewChapters = false,
    this.autoDownloadWifiOnly = true,
    this.autoDeleteReadDownloads = false,
    this.themeConfig = const DaoThemeConfig(),
    this.readerExtra = const ReaderExtraPreferences(),
  });

  bool get hasAcceptedCurrentLegal =>
      acceptedLegalVersion == LegalPolicies.currentVersion;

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
    bool? chapterNotificationsEnabled,
    Set<String>? disabledSourceIds,
    String? acceptedLegalVersion,
    DateTime? acceptedLegalAt,
    bool? ageVerified18Plus,
    Set<String>? mutedWords,
    String? videoAutoplayMode,
    bool? autoDownloadNewChapters,
    bool? autoDownloadWifiOnly,
    bool? autoDeleteReadDownloads,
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
      chapterNotificationsEnabled:
          chapterNotificationsEnabled ?? this.chapterNotificationsEnabled,
      disabledSourceIds: disabledSourceIds != null
          ? Set<String>.unmodifiable(
              disabledSourceIds.map((e) => e.trim().toLowerCase()),
            )
          : this.disabledSourceIds,
      acceptedLegalVersion: acceptedLegalVersion ?? this.acceptedLegalVersion,
      acceptedLegalAt: acceptedLegalAt ?? this.acceptedLegalAt,
      ageVerified18Plus: ageVerified18Plus ?? this.ageVerified18Plus,
      mutedWords: mutedWords != null
          ? Set<String>.unmodifiable(
              mutedWords
                  .map((e) => e.trim().toLowerCase())
                  .where((e) => e.isNotEmpty),
            )
          : this.mutedWords,
      videoAutoplayMode: videoAutoplayMode ?? this.videoAutoplayMode,
      autoDownloadNewChapters:
          autoDownloadNewChapters ?? this.autoDownloadNewChapters,
      autoDownloadWifiOnly: autoDownloadWifiOnly ?? this.autoDownloadWifiOnly,
      autoDeleteReadDownloads:
          autoDeleteReadDownloads ?? this.autoDeleteReadDownloads,
      themeConfig: nextThemeConfig,
      readerExtra: readerExtra ?? this.readerExtra,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'v': 8,
    'themeModeName': themeModeName,
    'includeNsfw': includeNsfw,
    'readerAmoledBackground': readerAmoledBackground,
    'readerNightDimOpacity': readerNightDimOpacity,
    'preferredReaderMode': ?preferredReaderMode,
    'readerTapZoneMode': readerTapZoneMode,
    'localeCode': ?localeCode,
    'chapterNotificationsEnabled': chapterNotificationsEnabled,
    if (disabledSourceIds.isNotEmpty)
      'disabledSourceIds': disabledSourceIds.toList(growable: false),
    'acceptedLegalVersion': ?acceptedLegalVersion,
    if (acceptedLegalAt != null)
      'acceptedLegalAt': acceptedLegalAt!.toUtc().toIso8601String(),
    'ageVerified18Plus': ageVerified18Plus,
    if (mutedWords.isNotEmpty) 'mutedWords': mutedWords.toList(growable: false),
    'videoAutoplayMode': videoAutoplayMode,
    'autoDownloadNewChapters': autoDownloadNewChapters,
    'autoDownloadWifiOnly': autoDownloadWifiOnly,
    'autoDeleteReadDownloads': autoDeleteReadDownloads,
    'themeConfig': themeConfig.toJson(),
    'readerExtra': readerExtra.toJson(),
  };

  static AppPreferencesData fromJson(Map<String, dynamic> json) {
    final dimRaw = json['readerNightDimOpacity'];
    final dim = dimRaw is num ? dimRaw.toDouble().clamp(0.0, 0.6) : 0.0;
    final readerMode = json['preferredReaderMode'];
    final tapZoneMode = json['readerTapZoneMode'];
    final rawLocale = json['localeCode'];
    final rawDisabledSources = json['disabledSourceIds'];
    final parsedDisabledSources = rawDisabledSources is List
        ? Set<String>.unmodifiable(
            rawDisabledSources
                .whereType<String>()
                .map((e) => e.trim().toLowerCase())
                .where((e) => e.isNotEmpty),
          )
        : const <String>{};
    final rawMutedWords = json['mutedWords'];
    final parsedMutedWords = rawMutedWords is List
        ? Set<String>.unmodifiable(
            rawMutedWords
                .whereType<String>()
                .map((e) => e.trim().toLowerCase())
                .where((e) => e.isNotEmpty),
          )
        : const <String>{};
    final rawLegalVersion = json['acceptedLegalVersion'];
    final rawLegalAt = json['acceptedLegalAt'];
    final rawAutoplay = json['videoAutoplayMode'];
    final videoAutoplay =
        rawAutoplay is String &&
            const {'wifi', 'always', 'off'}.contains(rawAutoplay)
        ? rawAutoplay
        : 'wifi';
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
      chapterNotificationsEnabled: json['chapterNotificationsEnabled'] != false,
      disabledSourceIds: parsedDisabledSources,
      acceptedLegalVersion:
          rawLegalVersion is String && rawLegalVersion.isNotEmpty
          ? rawLegalVersion
          : null,
      acceptedLegalAt: rawLegalAt is String
          ? DateTime.tryParse(rawLegalAt)?.toUtc()
          : null,
      ageVerified18Plus: json['ageVerified18Plus'] == true,
      mutedWords: parsedMutedWords,
      videoAutoplayMode: videoAutoplay,
      autoDownloadNewChapters: json['autoDownloadNewChapters'] == true,
      autoDownloadWifiOnly: json['autoDownloadWifiOnly'] != false,
      autoDeleteReadDownloads: json['autoDeleteReadDownloads'] == true,
      themeConfig: parsedTheme,
      readerExtra: parsedExtra,
    );
  }

  static bool _setEquals(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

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
          chapterNotificationsEnabled == other.chapterNotificationsEnabled &&
          _setEquals(disabledSourceIds, other.disabledSourceIds) &&
          acceptedLegalVersion == other.acceptedLegalVersion &&
          acceptedLegalAt == other.acceptedLegalAt &&
          ageVerified18Plus == other.ageVerified18Plus &&
          _setEquals(mutedWords, other.mutedWords) &&
          videoAutoplayMode == other.videoAutoplayMode &&
          autoDownloadNewChapters == other.autoDownloadNewChapters &&
          autoDownloadWifiOnly == other.autoDownloadWifiOnly &&
          autoDeleteReadDownloads == other.autoDeleteReadDownloads &&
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
    chapterNotificationsEnabled,
    Object.hashAllUnordered(disabledSourceIds),
    acceptedLegalVersion,
    acceptedLegalAt,
    ageVerified18Plus,
    Object.hashAllUnordered(mutedWords),
    videoAutoplayMode,
    autoDownloadNewChapters,
    autoDownloadWifiOnly,
    autoDeleteReadDownloads,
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

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import 'app_update_platform.dart';

/// Versão padrão compilada (sincronizada com `pubspec.yaml`; no Android o
/// runtime lê `versionName`/`versionCode` diretamente do `PackageManager`).
abstract final class AppBuildVersion {
  static const String fallbackVersion = '0.2.0';
  static const int fallbackBuildNumber = 2;
}

/// Comparador SemVer simples suportando tags como `v0.2.0`, `0.2.0+5` e `0.2.0-beta.1`.
class AppSemver implements Comparable<AppSemver> {
  final int major;
  final int minor;
  final int patch;
  final int build;
  final String? preRelease;

  const AppSemver({
    required this.major,
    required this.minor,
    required this.patch,
    this.build = 0,
    this.preRelease,
  });

  static AppSemver? tryParse(String raw, {int? overrideBuild}) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }

    int parsedBuild = overrideBuild ?? 0;
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) {
      final buildStr = s.substring(plusIdx + 1).trim();
      parsedBuild = int.tryParse(buildStr) ?? parsedBuild;
      s = s.substring(0, plusIdx);
    }

    String? pre;
    final dashIdx = s.indexOf('-');
    if (dashIdx >= 0) {
      pre = s.substring(dashIdx + 1).trim();
      if (pre.isEmpty) pre = null;
      s = s.substring(0, dashIdx);
    }

    final parts = s.split('.');
    if (parts.isEmpty) return null;
    final major = int.tryParse(parts[0]);
    final minor = parts.length > 1 ? int.tryParse(parts[1]) : 0;
    final patch = parts.length > 2 ? int.tryParse(parts[2]) : 0;
    if (major == null || minor == null || patch == null) return null;

    return AppSemver(
      major: major,
      minor: minor,
      patch: patch,
      build: parsedBuild,
      preRelease: pre,
    );
  }

  String get display =>
      'v$major.$minor.$patch${preRelease != null ? '-$preRelease' : ''}';

  @override
  int compareTo(AppSemver other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // Estável > pré-lançamento para mesmo major.minor.patch
    if (preRelease == null && other.preRelease != null) return 1;
    if (preRelease != null && other.preRelease == null) return -1;
    if (preRelease != null && other.preRelease != null) {
      final preCmp = preRelease!.compareTo(other.preRelease!);
      if (preCmp != 0) return preCmp;
    }
    if (build > 0 && other.build > 0 && build != other.build) {
      return build.compareTo(other.build);
    }
    return 0;
  }

  bool isNewerThan(AppSemver other) => compareTo(other) > 0;
}

class AppReleaseInfo {
  final String tagName;
  final AppSemver version;
  final String title;
  final String changelog;
  final String releasePageUrl;
  final String? assetName;
  final String? assetDownloadUrl;
  final int? assetSizeBytes;
  final String? expectedSha256;
  final DateTime? publishedAt;

  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.changelog,
    required this.releasePageUrl,
    this.assetName,
    this.assetDownloadUrl,
    this.assetSizeBytes,
    this.expectedSha256,
    this.publishedAt,
  });

  bool get hasDirectDownload =>
      assetDownloadUrl != null && assetDownloadUrl!.isNotEmpty;
}

class UpdateCheckResult {
  final AppSemver installedVersion;
  final AppReleaseInfo? latestRelease;
  final bool hasUpdate;

  const UpdateCheckResult({
    required this.installedVersion,
    this.latestRelease,
    required this.hasUpdate,
  });
}

/// Serviço de auto-atualização do DaoStream via **GitHub Releases** (ou manifesto
/// JSON HTTPS opcional) com validação SemVer, download em streaming com progresso,
/// checagem SHA-256 opcional e instalador nativo Android (`FileProvider`).
class AppUpdateService {
  static final RegExp _sha256InBodyPattern = RegExp(
    r'sha256\s*[:=]\s*([0-9a-fA-F]{64})',
    caseSensitive: false,
  );
  static final RegExp _sha256LinePattern = RegExp(
    r'^([0-9a-fA-F]{64})\s+\*?(.+)$',
  );

  final http.Client _client;
  final AppConfig _config;
  final UpdatePlatformKind _platform;
  final Future<InstalledAppVersion> Function() _readInstalledVersion;

  AppUpdateService({
    required AppConfig config,
    http.Client? client,
    UpdatePlatformKind? platform,
    Future<InstalledAppVersion> Function()? readInstalledVersion,
  }) : _config = config,
       _client = client ?? http.Client(),
       _platform = platform ?? currentUpdatePlatform(),
       _readInstalledVersion =
           readInstalledVersion ??
           (() => readInstalledAppVersion(
             fallbackVersion: AppBuildVersion.fallbackVersion,
             fallbackBuildNumber: AppBuildVersion.fallbackBuildNumber,
           ));

  Future<AppSemver> getInstalledVersion() async {
    final installed = await _readInstalledVersion();
    return AppSemver.tryParse(
          installed.versionName,
          overrideBuild: installed.buildNumber,
        ) ??
        const AppSemver(major: 0, minor: 1, patch: 0, build: 1);
  }

  Future<UpdateCheckResult> checkForUpdates() async {
    final installed = await getInstalledVersion();
    final release = _config.updateManifestUrl != null
        ? await _fetchFromCustomManifest(_config.updateManifestUrl!)
        : await _fetchFromGitHubReleases(_config.updateGithubRepo);

    if (release == null) {
      return UpdateCheckResult(
        installedVersion: installed,
        hasUpdate: false,
      );
    }

    return UpdateCheckResult(
      installedVersion: installed,
      latestRelease: release,
      hasUpdate: release.version.isNewerThan(installed),
    );
  }

  Future<String> downloadUpdate({
    required AppReleaseInfo release,
    UpdateDownloadProgress? onProgress,
  }) {
    final url = release.assetDownloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError(
        'Esta versão não possui instalador direto para a plataforma atual.',
      );
    }
    return downloadReleaseAssetToFile(
      client: _client,
      downloadUrl: url,
      fileName: release.assetName ?? 'daostream_${release.tagName}.apk',
      expectedSha256: release.expectedSha256,
      onProgress: onProgress,
    );
  }

  Future<bool> canInstallNatively() => canInstallPackagesNatively();

  Future<bool> openInstallSettings() => openInstallPermissionSettings();

  Future<bool> installDownloadedFile(String filePath) =>
      triggerNativeInstall(filePath);

  Future<AppReleaseInfo?> _fetchFromGitHubReleases(String repo) async {
    final cleanRepo = repo.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    if (!cleanRepo.contains('/')) return null;

    final uri = Uri.parse(
      'https://api.github.com/repos/$cleanRepo/releases/latest',
    );
    final response = await _client
        .get(
          uri,
          headers: const <String, String>{
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'DaoStream/Updater',
          },
        )
        .timeout(const Duration(seconds: 12));

    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw Exception(
        'GitHub Releases respondeu HTTP ${response.statusCode}.',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['draft'] == true) return null;

    final tagName = (decoded['tag_name'] as String? ?? '').trim();
    final version = AppSemver.tryParse(tagName);
    if (version == null) return null;

    final title = (decoded['name'] as String? ?? '').trim();
    final body = (decoded['body'] as String? ?? '').trim();
    final htmlUrl =
        NostrUrlValidator.sanitizeHttpsUrl(decoded['html_url'] as String?) ??
        'https://github.com/$cleanRepo/releases/latest';
    final publishedAt = DateTime.tryParse(
      decoded['published_at'] as String? ?? '',
    );

    final rawAssets = (decoded['assets'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);

    final picked = _pickBestAssetForPlatform(rawAssets, _platform);
    final assetName = picked?['name'] as String?;
    final assetUrl = NostrUrlValidator.sanitizeHttpsUrl(
      picked?['browser_download_url'] as String?,
    );
    final assetSize = (picked?['size'] as num?)?.toInt();

    var expectedSha = _extractSha256FromText(body);
    if (expectedSha == null && assetName != null) {
      expectedSha = await _tryFetchSha256FromAssets(rawAssets, assetName);
    }

    return AppReleaseInfo(
      tagName: tagName,
      version: version,
      title: title.isEmpty ? 'DaoStream ${version.display}' : title,
      changelog: body.isEmpty
          ? 'Melhorias de desempenho, estabilidade e correções.'
          : body,
      releasePageUrl: htmlUrl,
      assetName: assetName,
      assetDownloadUrl: assetUrl,
      assetSizeBytes: assetSize,
      expectedSha256: expectedSha,
      publishedAt: publishedAt,
    );
  }

  Future<AppReleaseInfo?> _fetchFromCustomManifest(String manifestUrl) async {
    final uri = Uri.parse(manifestUrl);
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw Exception('Manifesto de atualização respondeu HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) return null;

    final tagName = (decoded['version'] as String? ?? '').trim();
    final version = AppSemver.tryParse(tagName);
    if (version == null) return null;

    final apkUrl = NostrUrlValidator.sanitizeHttpsUrl(
      decoded['apkUrl'] as String?,
    );
    final winUrl = NostrUrlValidator.sanitizeHttpsUrl(
      decoded['windowsUrl'] as String?,
    );
    final pageUrl =
        NostrUrlValidator.sanitizeHttpsUrl(decoded['releaseUrl'] as String?) ??
        manifestUrl;

    final directUrl = switch (_platform) {
      UpdatePlatformKind.android => apkUrl,
      UpdatePlatformKind.windows => winUrl,
      _ => null,
    };

    return AppReleaseInfo(
      tagName: tagName,
      version: version,
      title: (decoded['title'] as String?)?.trim().isNotEmpty == true
          ? (decoded['title'] as String).trim()
          : 'DaoStream ${version.display}',
      changelog: (decoded['changelog'] as String? ?? '').trim(),
      releasePageUrl: pageUrl,
      assetName: directUrl != null ? Uri.parse(directUrl).pathSegments.last : null,
      assetDownloadUrl: directUrl,
      assetSizeBytes: (decoded['sizeBytes'] as num?)?.toInt(),
      expectedSha256: decoded['sha256'] as String?,
      publishedAt: DateTime.tryParse(decoded['publishedAt'] as String? ?? ''),
    );
  }

  Map<String, dynamic>? _pickBestAssetForPlatform(
    List<Map<String, dynamic>> assets,
    UpdatePlatformKind platform,
  ) {
    if (assets.isEmpty) return null;

    switch (platform) {
      case UpdatePlatformKind.android:
        final apks = assets.where((a) {
          final name = (a['name'] as String? ?? '').toLowerCase();
          return name.endsWith('.apk');
        }).toList();
        if (apks.isEmpty) return null;
        // Prefere APK universal ou arm64-v8a / release.
        for (final preferred in const ['universal', 'arm64', 'release']) {
          for (final apk in apks) {
            final name = (apk['name'] as String? ?? '').toLowerCase();
            if (name.contains(preferred)) return apk;
          }
        }
        return apks.first;

      case UpdatePlatformKind.windows:
        for (final ext in const ['.msix', '.exe', '.zip']) {
          for (final a in assets) {
            final name = (a['name'] as String? ?? '').toLowerCase();
            if (name.endsWith(ext) &&
                (ext != '.zip' || name.contains('windows') || name.contains('win'))) {
              return a;
            }
          }
        }
        return null;

      case UpdatePlatformKind.linux:
        for (final ext in const ['.appimage', '.deb', '.tar.gz']) {
          for (final a in assets) {
            final name = (a['name'] as String? ?? '').toLowerCase();
            if (name.endsWith(ext)) return a;
          }
        }
        return null;

      default:
        return null;
    }
  }

  String? _extractSha256FromText(String text) {
    final m = _sha256InBodyPattern.firstMatch(text);
    return m?.group(1)?.toLowerCase();
  }

  Future<String?> _tryFetchSha256FromAssets(
    List<Map<String, dynamic>> assets,
    String targetAssetName,
  ) async {
    Map<String, dynamic>? sumAsset;
    final lowerTarget = targetAssetName.toLowerCase();

    for (final a in assets) {
      final name = (a['name'] as String? ?? '').toLowerCase();
      if (name == '$lowerTarget.sha256' ||
          name == 'sha256sums.txt' ||
          name == 'sha256sums' ||
          name == 'checksums.txt') {
        sumAsset = a;
        break;
      }
    }
    if (sumAsset == null) return null;

    final url = NostrUrlValidator.sanitizeHttpsUrl(
      sumAsset['browser_download_url'] as String?,
    );
    if (url == null) return null;

    try {
      final res = await _client
          .get(Uri.parse(url), headers: const {'User-Agent': 'DaoStream/Updater'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      for (final line in res.body.split(RegExp(r'\r?\n'))) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        final match = _sha256LinePattern.firstMatch(trimmed);
        if (match != null) {
          final hash = match.group(1)!.toLowerCase();
          final file = match.group(2)!.trim().toLowerCase();
          if (file == lowerTarget || file.endsWith('/$lowerTarget')) {
            return hash;
          }
        } else if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(trimmed)) {
          return trimmed.toLowerCase();
        }
      }
    } catch (_) {
      // Sem checksum disponível — prossegue sem travar atualização.
    }
    return null;
  }
}

final appUpdateServiceProvider = Provider<AppUpdateService>(
  (ref) => AppUpdateService(config: ref.watch(appConfigProvider)),
);

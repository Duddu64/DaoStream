import '../nostr/nostr_kinds.dart';
import '../nostr/nostr_parsers.dart';

enum AppEnvironment { dev, staging, prod }

/// Configuração centralizada por ambiente via `--dart-define`.
///
/// Exemplo de build:
/// `flutter run --dart-define=APP_ENV=prod --dart-define=NOSTR_RELAYS=wss://relay.daostream.app,wss://nos.lol --dart-define=BLOSSOM_SERVERS=https://blossom.daostream.app`
class AppConfig {
  static const String _envName = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'dev',
  );
  static const String _envBlossomServers = String.fromEnvironment(
    'BLOSSOM_SERVERS',
  );
  static const int _envMaxImageCacheMb = int.fromEnvironment(
    'MAX_IMAGE_CACHE_MB',
    defaultValue: 80,
  );
  static const int _envMaxDecodedWidthPx = int.fromEnvironment(
    'MAX_DECODED_IMAGE_WIDTH_PX',
    defaultValue: 1440,
  );
  static const String _envUpdateRepo = String.fromEnvironment(
    'UPDATE_REPO',
    defaultValue: 'Duddu64/DaoStream',
  );
  static const String _envUpdateManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
  );
  static const bool _envEnableThirdPartySources = bool.fromEnvironment(
    'ENABLE_THIRD_PARTY_SOURCES',
    defaultValue: true,
  );
  /// Endpoint padrão do DaoStream Gateway (Cloudflare Workers + D1).
  /// Pode ser sobrescrito via `--dart-define=GATEWAY_API_URL=https://...`
  /// ou desativado via `--dart-define=GATEWAY_API_URL=none`.
  static const String defaultGatewayApiUrl =
      'https://daostream-gateway.dao-do-stream.workers.dev';

  static const String _envGatewayApiUrl = String.fromEnvironment(
    'GATEWAY_API_URL',
    defaultValue: defaultGatewayApiUrl,
  );
  static const bool _envEnableAds = bool.fromEnvironment(
    'ENABLE_ADS',
    defaultValue: true,
  );
  static const String _envStartioAppId = String.fromEnvironment(
    'STARTIO_APP_ID',
  );
  static const String _envUnityGameIdAndroid = String.fromEnvironment(
    'UNITY_GAME_ID_ANDROID',
  );
  static const String _envUnityBannerPlacement = String.fromEnvironment(
    'UNITY_BANNER_PLACEMENT',
    defaultValue: 'Banner_Android',
  );
  static const String _envUnityInterstitialPlacement = String.fromEnvironment(
    'UNITY_INTERSTITIAL_PLACEMENT',
    defaultValue: 'Interstitial_Android',
  );
  static const String _envUnityRewardedPlacement = String.fromEnvironment(
    'UNITY_REWARDED_PLACEMENT',
    defaultValue: 'Rewarded_Android',
  );
  static const bool _envSdkAdsTestMode = bool.fromEnvironment(
    'SDK_ADS_TEST_MODE',
    defaultValue: false,
  );

  /// Servidores Blossom públicos ativos por padrão.
  /// Sobrescreva via `--dart-define=BLOSSOM_SERVERS=https://seu-blossom.tld,...`
  /// quando o servidor Blossom dedicado estiver publicado no DNS.
  static const List<String> defaultBlossomServers = <String>[
    'https://blossom.primal.net',
    'https://cdn.satellite.earth',
  ];

  final AppEnvironment environment;
  final List<String> bootstrapRelays;
  final List<String> blossomServers;
  final int maxImageCacheBytes;
  final int maxImageCacheEntries;
  final int maxDecodedImageWidthPx;
  final Duration cacheFlushDebounce;
  final bool enableVerboseLogs;
  final bool enableThirdPartySources;
  final bool enableAds;
  final String? startioAppId;
  final String? unityGameIdAndroid;
  final String unityBannerPlacement;
  final String unityInterstitialPlacement;
  final String unityRewardedPlacement;
  final bool sdkAdsTestMode;
  final String? gatewayApiUrl;
  final String updateGithubRepo;
  final String? updateManifestUrl;

  const AppConfig({
    required this.environment,
    required this.bootstrapRelays,
    required this.blossomServers,
    required this.maxImageCacheBytes,
    required this.maxImageCacheEntries,
    required this.maxDecodedImageWidthPx,
    required this.cacheFlushDebounce,
    required this.enableVerboseLogs,
    this.enableThirdPartySources = true,
    this.enableAds = true,
    this.startioAppId,
    this.unityGameIdAndroid,
    this.unityBannerPlacement = 'Banner_Android',
    this.unityInterstitialPlacement = 'Interstitial_Android',
    this.unityRewardedPlacement = 'Rewarded_Android',
    this.sdkAdsTestMode = false,
    this.gatewayApiUrl,
    this.updateGithubRepo = 'Duddu64/DaoStream',
    this.updateManifestUrl,
  });

  factory AppConfig.fromEnvironment() {
    return AppConfig.fromValues(
      envName: _envName,
      relaysCsv: null,
      blossomCsv: _envBlossomServers,
      maxImageCacheMb: _envMaxImageCacheMb,
      maxDecodedWidthPx: _envMaxDecodedWidthPx,
      enableThirdPartySources: _envEnableThirdPartySources,
      enableAds: _envEnableAds,
      startioAppId: _envStartioAppId,
      unityGameIdAndroid: _envUnityGameIdAndroid,
      unityBannerPlacement: _envUnityBannerPlacement,
      unityInterstitialPlacement: _envUnityInterstitialPlacement,
      unityRewardedPlacement: _envUnityRewardedPlacement,
      sdkAdsTestMode: _envSdkAdsTestMode,
      gatewayApiUrl: _envGatewayApiUrl,
      updateGithubRepo: _envUpdateRepo,
      updateManifestUrl: _envUpdateManifestUrl,
    );
  }

  factory AppConfig.fromValues({
    required String envName,
    String? relaysCsv,
    String? blossomCsv,
    int maxImageCacheMb = 80,
    int maxDecodedWidthPx = 1440,
    bool enableThirdPartySources = true,
    bool enableAds = true,
    String? startioAppId,
    String? unityGameIdAndroid,
    String unityBannerPlacement = 'Banner_Android',
    String unityInterstitialPlacement = 'Interstitial_Android',
    String unityRewardedPlacement = 'Rewarded_Android',
    bool sdkAdsTestMode = false,
    String? gatewayApiUrl,
    String updateGithubRepo = 'Duddu64/DaoStream',
    String? updateManifestUrl,
  }) {
    final env = switch (envName.trim().toLowerCase()) {
      'prod' || 'production' => AppEnvironment.prod,
      'staging' || 'stage' => AppEnvironment.staging,
      _ => AppEnvironment.dev,
    };

    final relays = relaysCsv != null && relaysCsv.trim().isNotEmpty
        ? relaysCsv
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.startsWith('wss://'))
              .toSet()
              .toList(growable: false)
        : NostrRelayConfig.resolveBootstrapRelays();

    final blossoms = blossomCsv != null && blossomCsv.trim().isNotEmpty
        ? blossomCsv
              .split(',')
              .map(NostrUrlValidator.sanitizeHttpsUrl)
              .whereType<String>()
              .toSet()
              .toList(growable: false)
        : defaultBlossomServers;

    final safeCacheMb = maxImageCacheMb.clamp(20, 256);
    final safeMaxWidth = maxDecodedWidthPx.clamp(480, 2560);

    return AppConfig(
      environment: env,
      bootstrapRelays: relays.isEmpty
          ? NostrRelayConfig.defaultRelays
          : List.unmodifiable(relays),
      blossomServers: blossoms.isEmpty
          ? defaultBlossomServers
          : List.unmodifiable(blossoms),
      maxImageCacheBytes: safeCacheMb * 1024 * 1024,
      maxImageCacheEntries: 120,
      maxDecodedImageWidthPx: safeMaxWidth,
      cacheFlushDebounce: const Duration(seconds: 2),
      enableVerboseLogs: env != AppEnvironment.prod,
      enableThirdPartySources: enableThirdPartySources,
      enableAds: enableAds,
      startioAppId: (startioAppId ?? '').trim().isEmpty
          ? null
          : startioAppId!.trim(),
      unityGameIdAndroid: (unityGameIdAndroid ?? '').trim().isEmpty
          ? null
          : unityGameIdAndroid!.trim(),
      unityBannerPlacement: unityBannerPlacement.trim().isEmpty
          ? 'Banner_Android'
          : unityBannerPlacement.trim(),
      unityInterstitialPlacement: unityInterstitialPlacement.trim().isEmpty
          ? 'Interstitial_Android'
          : unityInterstitialPlacement.trim(),
      unityRewardedPlacement: unityRewardedPlacement.trim().isEmpty
          ? 'Rewarded_Android'
          : unityRewardedPlacement.trim(),
      sdkAdsTestMode: sdkAdsTestMode,
      gatewayApiUrl:
          (gatewayApiUrl ?? '').trim().toLowerCase() == 'none'
              ? null
              : NostrUrlValidator.sanitizeHttpsUrl(gatewayApiUrl),
      updateGithubRepo: updateGithubRepo.trim().isEmpty
          ? 'Duddu64/DaoStream'
          : updateGithubRepo.trim(),
      updateManifestUrl: NostrUrlValidator.sanitizeHttpsUrl(updateManifestUrl),
    );
  }
}

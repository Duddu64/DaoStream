import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:startapp_sdk/startapp.dart';
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

import '../../core/observability/app_logger.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/monetization.dart';

/// Contrato plugável para SDKs de anúncios nativos (Start.io / Unity Ads).
///
/// Isolado por plataforma: nunca inicializa em Web, Windows, Linux ou testes,
/// nem para assinantes Plus/Pro, nem antes do aceite de privacidade (LGPD).
abstract interface class ISdkAdAdapter {
  SdkAdProviderType get providerType;
  bool get isSupportedOnPlatform;
  bool get isConfigured;

  Future<void> configure({required bool testMode});

  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  });

  Future<bool> showInterstitial({required String placementTag});

  /// Pré-carrega um vídeo premiado em segundo plano para reduzir timeouts frios.
  Future<bool> preloadRewardedVideo({required String placementTag});

  /// Exibe vídeo premiado voluntário e retorna `true` apenas quando o usuário
  /// completa a exibição do vídeo (para liberar o passe temporário sem anúncios).
  Future<bool> showRewardedVideo({required String placementTag});
}

/// Implementação segura sem efeitos colaterais para Web, Windows, Linux e testes.
class NoOpSdkAdAdapter implements ISdkAdAdapter {
  const NoOpSdkAdAdapter();

  @override
  SdkAdProviderType get providerType => SdkAdProviderType.none;

  @override
  bool get isSupportedOnPlatform => false;

  @override
  bool get isConfigured => false;

  @override
  Future<void> configure({required bool testMode}) async {}

  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) => null;

  @override
  Future<bool> showInterstitial({required String placementTag}) async => false;

  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async =>
      false;

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async => false;
}

/// Política rigorosa de cooldown anti-intrusão para Interstitials no fim de capítulo:
/// só permite exibir se o leitor concluiu ao menos `chaptersPerInterstitial`
/// capítulos desde o último interstitial E se passaram `interstitialCooldownMin`
/// minutos desde a última exibição.
class InterstitialCooldownPolicy {
  int _chaptersSinceLastShown = 0;
  DateTime? _lastShownAt;

  int get chaptersSinceLastShown => _chaptersSinceLastShown;
  DateTime? get lastShownAt => _lastShownAt;

  bool registerChapterAndCheckEligible({
    required SdkAdsRemoteConfig config,
    DateTime? now,
  }) {
    _chaptersSinceLastShown++;
    if (_chaptersSinceLastShown < config.chaptersPerInterstitial) {
      return false;
    }
    final current = (now ?? DateTime.now()).toUtc();
    if (_lastShownAt != null &&
        current.difference(_lastShownAt!) <
            Duration(minutes: config.interstitialCooldownMin)) {
      return false;
    }
    return true;
  }

  void markShown({DateTime? now}) {
    _chaptersSinceLastShown = 0;
    _lastShownAt = (now ?? DateTime.now()).toUtc();
  }

  void reset() {
    _chaptersSinceLastShown = 0;
    _lastShownAt = null;
  }
}

/// Adaptador oficial **Start.io (`startapp_sdk`)** para Android (amigável a APK direto).
///
/// Splash e Return Ads são explicitamente desativados em `AndroidManifest.xml`.
class StartIoSdkAdAdapter implements ISdkAdAdapter {
  final String? _appId;
  final AppLogger? _logger;
  bool? _lastTestMode;
  StartAppRewardedVideoAd? _preloadedRewarded;
  Completer<bool>? _preloadedRewardedCompleter;
  bool _preloadedRewardedCompleted = false;
  bool _preloadingRewarded = false;

  StartIoSdkAdAdapter({required String? appId, AppLogger? logger})
    : _appId = appId?.trim(),
      _logger = logger;

  @override
  SdkAdProviderType get providerType => SdkAdProviderType.startio;

  @override
  bool get isSupportedOnPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  bool get isConfigured {
    final id = _appId;
    return isSupportedOnPlatform &&
        id != null &&
        id.isNotEmpty &&
        id != '000000000';
  }

  @override
  Future<void> configure({required bool testMode}) async {
    if (!isConfigured || _lastTestMode == testMode) return;
    _lastTestMode = testMode;
    _clearPreloadedRewarded();
    try {
      await StartAppSdk().setTestAdsEnabled(testMode);
      _logger?.info(
        'StartIoAds',
        'Start.io SDK configurado (testMode=$testMode).',
      );
    } catch (e) {
      _logger?.warning(
        'StartIoAds',
        'Falha ao configurar Start.io SDK',
        error: e,
      );
    }
  }

  void _clearPreloadedRewarded() {
    _preloadedRewarded?.dispose();
    _preloadedRewarded = null;
    if (_preloadedRewardedCompleter != null &&
        !_preloadedRewardedCompleter!.isCompleted) {
      _preloadedRewardedCompleter!.complete(_preloadedRewardedCompleted);
    }
    _preloadedRewardedCompleter = null;
    _preloadedRewardedCompleted = false;
  }

  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) {
    if (!isConfigured) return null;
    return _StartIoBannerHost(
      placementTag: placementTag,
      onImpression: onImpression,
      onClick: onClick,
      logger: _logger,
    );
  }

  @override
  Future<bool> showInterstitial({required String placementTag}) async {
    if (!isConfigured) return false;
    for (var attempt = 0; attempt < 2; attempt++) {
      final completer = Completer<bool>();
      StartAppInterstitialAd? ad;

      void finish(bool shown) {
        ad?.dispose();
        ad = null;
        if (!completer.isCompleted) completer.complete(shown);
      }

      try {
        ad = await StartAppSdk().loadInterstitialAd(
          prefs: StartAppAdPreferences(adTag: placementTag),
          onAdDisplayed: () {},
          onAdHidden: () => finish(true),
          onAdNotDisplayed: () => finish(false),
        );
        final displayed = await ad!.show();
        if (!displayed) {
          finish(false);
        }
        return completer.future.timeout(
          const Duration(seconds: 60),
          onTimeout: () {
            finish(false);
            return false;
          },
        );
      } catch (e) {
        finish(false);
        final errStr = '$e'.toLowerCase();
        final shouldRetry =
            attempt == 0 &&
            (errStr.contains('timeout') || errStr.contains('retry'));
        if (shouldRetry) {
          await Future<void>.delayed(const Duration(milliseconds: 600));
          continue;
        }
        _logger?.warning(
          'StartIoAds',
          'Falha ao carregar/exibir interstitial ($placementTag)',
          error: e,
        );
        return false;
      }
    }
    return false;
  }

  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async {
    if (!isConfigured || _preloadedRewarded != null || _preloadingRewarded) {
      return _preloadedRewarded != null;
    }
    _preloadingRewarded = true;
    try {
      final completer = Completer<bool>();
      _preloadedRewardedCompleted = false;
      final loaded = await StartAppSdk().loadRewardedVideoAd(
        prefs: StartAppAdPreferences(adTag: placementTag),
        onVideoCompleted: () => _preloadedRewardedCompleted = true,
        onAdHidden: () {
          _preloadedRewarded?.dispose();
          _preloadedRewarded = null;
          if (!completer.isCompleted) {
            completer.complete(_preloadedRewardedCompleted);
          }
        },
        onAdNotDisplayed: () {
          _preloadedRewarded?.dispose();
          _preloadedRewarded = null;
          if (!completer.isCompleted) completer.complete(false);
        },
      );
      _preloadedRewarded = loaded;
      _preloadedRewardedCompleter = completer;
      return true;
    } catch (e) {
      _logger?.debug(
        'StartIoAds',
        'Preload de vídeo premiado ($placementTag) indisponível: $e',
      );
      return false;
    } finally {
      _preloadingRewarded = false;
    }
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async {
    if (!isConfigured) return false;

    // 1) Se já houver um vídeo premiado pré-carregado, exibe imediatamente.
    final cached = _preloadedRewarded;
    final cachedCompleter = _preloadedRewardedCompleter;
    if (cached != null && cachedCompleter != null) {
      _preloadedRewarded = null;
      _preloadedRewardedCompleter = null;
      try {
        final displayed = await cached.show();
        if (!displayed) {
          cached.dispose();
          if (!cachedCompleter.isCompleted) cachedCompleter.complete(false);
          return false;
        }
        return cachedCompleter.future.timeout(
          const Duration(seconds: 120),
          onTimeout: () {
            cached.dispose();
            return _preloadedRewardedCompleted;
          },
        );
      } catch (e) {
        cached.dispose();
        _logger?.warning(
          'StartIoAds',
          'Falha ao exibir vídeo pré-carregado ($placementTag)',
          error: e,
        );
      }
    }

    // 2) Cold-load com 1 retry automático caso o plugin dê timeout (3s) ou status 204/retry.
    for (var attempt = 0; attempt < 2; attempt++) {
      final completer = Completer<bool>();
      StartAppRewardedVideoAd? ad;
      var rewarded = false;

      void finish() {
        ad?.dispose();
        ad = null;
        if (!completer.isCompleted) completer.complete(rewarded);
      }

      try {
        ad = await StartAppSdk().loadRewardedVideoAd(
          prefs: StartAppAdPreferences(adTag: placementTag),
          onVideoCompleted: () => rewarded = true,
          onAdHidden: finish,
          onAdNotDisplayed: finish,
        );
        final displayed = await ad!.show();
        if (!displayed) {
          finish();
        }
        return completer.future.timeout(
          const Duration(seconds: 120),
          onTimeout: () {
            finish();
            return rewarded;
          },
        );
      } catch (e) {
        finish();
        final errStr = '$e'.toLowerCase();
        final shouldRetry =
            attempt == 0 &&
            (errStr.contains('timeout') || errStr.contains('retry'));
        if (shouldRetry) {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          continue;
        }
        _logger?.warning(
          'StartIoAds',
          'Falha ao carregar/exibir vídeo premiado ($placementTag)',
          error: e,
        );
        return false;
      }
    }
    return false;
  }
}

class _StartIoBannerHost extends StatefulWidget {
  final String placementTag;
  final VoidCallback? onImpression;
  final VoidCallback? onClick;
  final AppLogger? logger;

  const _StartIoBannerHost({
    required this.placementTag,
    this.onImpression,
    this.onClick,
    this.logger,
  });

  @override
  State<_StartIoBannerHost> createState() => _StartIoBannerHostState();
}

class _StartIoBannerHostState extends State<_StartIoBannerHost> {
  StartAppBannerAd? _bannerAd;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _loadBanner();
  }

  Future<void> _loadBanner() async {
    try {
      final loaded = await StartAppSdk().loadBannerAd(
        StartAppBannerType.BANNER,
        prefs: StartAppAdPreferences(adTag: widget.placementTag),
        onAdImpression: widget.onImpression,
        onAdClicked: widget.onClick,
      );
      if (_disposed || !mounted) {
        loaded.dispose();
        return;
      }
      setState(() => _bannerAd = loaded);
    } catch (e) {
      widget.logger?.debug(
        'StartIoAds',
        'Banner indisponível para ${widget.placementTag}: $e',
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _bannerAd?.dispose();
    _bannerAd = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _bannerAd;
    if (ad == null) return const SizedBox.shrink();
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: StartAppBanner(ad),
      ),
    );
  }
}

/// Adaptador **Unity Ads (`unity_ads_plugin`)** para Android — excelente
/// preenchimento em Vídeo Premiado (*Rewarded Video*) e Interstitial, usado
/// individualmente ou como fallback automático do Start.io em caso de `204 No Fill`.
class UnitySdkAdAdapter implements ISdkAdAdapter {
  final String? _gameId;
  final String bannerPlacementId;
  final String interstitialPlacementId;
  final String rewardedPlacementId;
  final AppLogger? _logger;

  bool _initialized = false;
  bool? _lastTestMode;
  bool _rewardedLoaded = false;
  bool _loadingRewarded = false;

  UnitySdkAdAdapter({
    required String? gameId,
    this.bannerPlacementId = 'Banner_Android',
    this.interstitialPlacementId = 'Interstitial_Android',
    this.rewardedPlacementId = 'Rewarded_Android',
    AppLogger? logger,
  }) : _gameId = gameId?.trim(),
       _logger = logger;

  @override
  SdkAdProviderType get providerType => SdkAdProviderType.unity;

  @override
  bool get isSupportedOnPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  bool get isConfigured {
    final id = _gameId;
    return isSupportedOnPlatform && id != null && id.isNotEmpty;
  }

  @override
  Future<void> configure({required bool testMode}) async {
    if (!isConfigured) return;
    if (_initialized && _lastTestMode == testMode) return;
    _lastTestMode = testMode;
    _rewardedLoaded = false;

    final initCompleter = Completer<void>();
    try {
      await UnityAds.setPrivacyConsent(PrivacyConsentType.gdpr, true);
      await UnityAds.setPrivacyConsent(PrivacyConsentType.ccpa, true);
      await UnityAds.init(
        gameId: _gameId!,
        testMode: testMode,
        onComplete: () {
          _initialized = true;
          _logger?.info(
            'UnityAds',
            'Unity Ads SDK inicializado (testMode=$testMode).',
          );
          if (!initCompleter.isCompleted) initCompleter.complete();
        },
        onFailed: (error, message) {
          _logger?.warning(
            'UnityAds',
            'Falha ao inicializar Unity Ads ($error): $message',
          );
          if (!initCompleter.isCompleted) initCompleter.complete();
        },
      );
      await initCompleter.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () {},
      );
    } catch (e) {
      _logger?.warning(
        'UnityAds',
        'Erro ao configurar Unity Ads SDK',
        error: e,
      );
    }
  }

  Future<bool> _loadPlacement(String placementId) async {
    final completer = Completer<bool>();
    try {
      await UnityAds.load(
        placementId: placementId,
        onComplete: (_) {
          if (!completer.isCompleted) completer.complete(true);
        },
        onFailed: (_, error, message) {
          _logger?.debug(
            'UnityAds',
            'Falha ao carregar placement $placementId ($error): $message',
          );
          if (!completer.isCompleted) completer.complete(false);
        },
      );
      return await completer.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => false,
      );
    } catch (e) {
      _logger?.warning(
        'UnityAds',
        'Exceção ao carregar placement $placementId',
        error: e,
      );
      return false;
    }
  }

  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) {
    if (!isConfigured || !_initialized) return null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: UnityBannerAd(
          placementId: bannerPlacementId,
          size: BannerSize.standard,
          onShown: (_) => onImpression?.call(),
          onClick: (_) => onClick?.call(),
          onFailed: (_, error, message) {
            _logger?.debug(
              'UnityAds',
              'Banner indisponível ($placementTag / $error): $message',
            );
          },
        ),
      ),
    );
  }

  @override
  Future<bool> showInterstitial({required String placementTag}) async {
    if (!isConfigured) return false;
    if (!_initialized) {
      await configure(testMode: _lastTestMode ?? false);
      if (!_initialized) return false;
    }
    final loaded = await _loadPlacement(interstitialPlacementId);
    if (!loaded) return false;

    final completer = Completer<bool>();
    try {
      await UnityAds.showVideoAd(
        placementId: interstitialPlacementId,
        onComplete: (_) {
          if (!completer.isCompleted) completer.complete(true);
        },
        onSkipped: (_) {
          if (!completer.isCompleted) completer.complete(true);
        },
        onFailed: (_, error, message) {
          _logger?.warning(
            'UnityAds',
            'Falha ao exibir interstitial ($error): $message',
          );
          if (!completer.isCompleted) completer.complete(false);
        },
      );
      return await completer.future.timeout(
        const Duration(seconds: 60),
        onTimeout: () => false,
      );
    } catch (e) {
      _logger?.warning(
        'UnityAds',
        'Erro ao exibir interstitial Unity',
        error: e,
      );
      return false;
    }
  }

  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async {
    if (!isConfigured) return false;
    if (_rewardedLoaded || _loadingRewarded) return _rewardedLoaded;
    if (!_initialized) {
      await configure(testMode: _lastTestMode ?? false);
      if (!_initialized) return false;
    }
    _loadingRewarded = true;
    try {
      final loaded = await _loadPlacement(rewardedPlacementId);
      _rewardedLoaded = loaded;
      return loaded;
    } finally {
      _loadingRewarded = false;
    }
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async {
    if (!isConfigured) return false;
    if (!_initialized) {
      await configure(testMode: _lastTestMode ?? false);
      if (!_initialized) return false;
    }
    if (!_rewardedLoaded) {
      final loaded = await _loadPlacement(rewardedPlacementId);
      if (!loaded) return false;
    }
    _rewardedLoaded = false;

    final completer = Completer<bool>();
    try {
      await UnityAds.showVideoAd(
        placementId: rewardedPlacementId,
        onComplete: (_) {
          if (!completer.isCompleted) completer.complete(true);
        },
        onSkipped: (_) {
          if (!completer.isCompleted) completer.complete(false);
        },
        onFailed: (_, error, message) {
          _logger?.warning(
            'UnityAds',
            'Falha ao exibir vídeo premiado Unity ($error): $message',
          );
          if (!completer.isCompleted) completer.complete(false);
        },
      );
      return await completer.future.timeout(
        const Duration(seconds: 120),
        onTimeout: () => false,
      );
    } catch (e) {
      _logger?.warning(
        'UnityAds',
        'Erro ao exibir vídeo premiado Unity',
        error: e,
      );
      return false;
    }
  }
}

/// Adaptador em **cascata (Waterfall)** que tenta múltiplos SDKs em ordem de
/// prioridade (ex.: Start.io → Unity Ads). Se o primário devolver `204 No Fill`
/// ou timeout, cai automaticamente no secundário sem exibir erro ao usuário.
class WaterfallSdkAdAdapter implements ISdkAdAdapter {
  final List<ISdkAdAdapter> _adapters;
  final AppLogger? _logger;

  WaterfallSdkAdAdapter(List<ISdkAdAdapter> adapters, {AppLogger? logger})
    : _adapters = List<ISdkAdAdapter>.unmodifiable(
        adapters.where((a) => a.isConfigured),
      ),
      _logger = logger;

  List<ISdkAdAdapter> get activeAdapters => _adapters;

  @override
  SdkAdProviderType get providerType => SdkAdProviderType.auto;

  @override
  bool get isSupportedOnPlatform =>
      _adapters.any((a) => a.isSupportedOnPlatform);

  @override
  bool get isConfigured => _adapters.isNotEmpty;

  @override
  Future<void> configure({required bool testMode}) async {
    if (_adapters.isEmpty) return;
    await Future.wait(
      _adapters.map((adapter) => adapter.configure(testMode: testMode)),
    );
  }

  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) {
    for (final adapter in _adapters) {
      final widget = adapter.buildBannerWidget(
        placementTag: placementTag,
        onImpression: onImpression,
        onClick: onClick,
      );
      if (widget != null) return widget;
    }
    return null;
  }

  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async {
    if (_adapters.isEmpty) return false;
    final results = await Future.wait(
      _adapters.map(
        (adapter) => adapter.preloadRewardedVideo(placementTag: placementTag),
      ),
    );
    return results.any((ok) => ok);
  }

  @override
  Future<bool> showInterstitial({required String placementTag}) async {
    for (final adapter in _adapters) {
      final shown = await adapter.showInterstitial(placementTag: placementTag);
      if (shown) return true;
      _logger?.debug(
        'AdWaterfall',
        'Interstitial sem preenchimento em ${adapter.providerType.name}; tentando próximo provedor...',
      );
    }
    return false;
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async {
    for (final adapter in _adapters) {
      final rewarded = await adapter.showRewardedVideo(
        placementTag: placementTag,
      );
      if (rewarded) return true;
      _logger?.info(
        'AdWaterfall',
        'Vídeo premiado indisponível em ${adapter.providerType.name}; acionando fallback automático...',
      );
    }
    return false;
  }
}

/// Registro central de adaptadores SDK configurados no build atual,
/// resolvendo dinamicamente o modo selecionado no Painel Admin (`none`, `startio`, `unity`, `auto`).
class SdkAdAdapterRegistry {
  final ISdkAdAdapter startio;
  final ISdkAdAdapter unity;
  final ISdkAdAdapter waterfall;
  final ISdkAdAdapter defaultAdapter;

  SdkAdAdapterRegistry({
    required this.startio,
    required this.unity,
    AppLogger? logger,
  }) : waterfall = WaterfallSdkAdAdapter(
         <ISdkAdAdapter>[startio, unity],
         logger: logger,
       ),
       defaultAdapter = _pickDefault(startio, unity, logger);

  static ISdkAdAdapter _pickDefault(
    ISdkAdAdapter startio,
    ISdkAdAdapter unity,
    AppLogger? logger,
  ) {
    if (startio.isConfigured && unity.isConfigured) {
      return WaterfallSdkAdAdapter(<ISdkAdAdapter>[startio, unity], logger: logger);
    }
    if (startio.isConfigured) return startio;
    if (unity.isConfigured) return unity;
    return const NoOpSdkAdAdapter();
  }

  ISdkAdAdapter resolve(SdkAdProviderType requested) {
    return switch (requested) {
      SdkAdProviderType.none => const NoOpSdkAdAdapter(),
      SdkAdProviderType.startio =>
        startio.isConfigured ? startio : const NoOpSdkAdAdapter(),
      SdkAdProviderType.unity =>
        unity.isConfigured ? unity : const NoOpSdkAdAdapter(),
      SdkAdProviderType.auto =>
        waterfall.isConfigured ? waterfall : const NoOpSdkAdAdapter(),
    };
  }
}

final sdkAdRegistryProvider = Provider<SdkAdAdapterRegistry>((ref) {
  final config = ref.watch(appConfigProvider);
  final logger = ref.read(appLoggerProvider);
  if (!config.enableAds) {
    return SdkAdAdapterRegistry(
      startio: const NoOpSdkAdAdapter(),
      unity: const NoOpSdkAdAdapter(),
      logger: logger,
    );
  }
  final startio = StartIoSdkAdAdapter(
    appId: config.startioAppId,
    logger: logger,
  );
  final unity = UnitySdkAdAdapter(
    gameId: config.unityGameIdAndroid,
    bannerPlacementId: config.unityBannerPlacement,
    interstitialPlacementId: config.unityInterstitialPlacement,
    rewardedPlacementId: config.unityRewardedPlacement,
    logger: logger,
  );
  return SdkAdAdapterRegistry(
    startio: startio.isConfigured ? startio : const NoOpSdkAdAdapter(),
    unity: unity.isConfigured ? unity : const NoOpSdkAdAdapter(),
    logger: logger,
  );
});

final sdkAdAdapterProvider = Provider<ISdkAdAdapter>((ref) {
  return ref.watch(sdkAdRegistryProvider).defaultAdapter;
});

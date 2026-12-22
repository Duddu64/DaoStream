import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:startapp_sdk/startapp.dart';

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
  bool _configured = false;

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
    if (!isConfigured || _configured) return;
    _configured = true;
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
      _logger?.warning(
        'StartIoAds',
        'Falha ao carregar/exibir interstitial ($placementTag)',
        error: e,
      );
      finish(false);
      return false;
    }
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async {
    if (!isConfigured) return false;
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
      _logger?.warning(
        'StartIoAds',
        'Falha ao carregar/exibir vídeo premiado ($placementTag)',
        error: e,
      );
      finish();
      return false;
    }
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

final sdkAdAdapterProvider = Provider<ISdkAdAdapter>((ref) {
  final config = ref.watch(appConfigProvider);
  final logger = ref.read(appLoggerProvider);
  if (!config.enableAds) return const NoOpSdkAdAdapter();
  final adapter = StartIoSdkAdAdapter(
    appId: config.startioAppId,
    logger: logger,
  );
  return adapter.isConfigured ? adapter : const NoOpSdkAdAdapter();
});

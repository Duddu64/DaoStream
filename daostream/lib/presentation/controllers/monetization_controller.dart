import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/providers/network.dart';
import '../../data/services/gateway_session_service.dart';
import '../../data/services/sdk_ad_service.dart';
import '../../domain/entities/monetization.dart';
import 'auth_controller.dart';
import 'catalog_controller.dart';
import 'preferences_controller.dart';

class MonetizationState {
  final UserEntitlement entitlement;
  final Map<AdPlacement, List<NativeAdItem>> adsByPlacement;
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? activeCatalogKeyId;
  final int loadedCatalogKeysCount;
  final bool authenticatedSession;
  final bool isAdmin;
  final String? affiliateAmazonTag;
  final SdkAdsRemoteConfig sdkAds;
  final DateTime? rewardedAdFreeUntil;
  final String? errorMessage;

  const MonetizationState({
    this.entitlement = const UserEntitlement(),
    this.adsByPlacement = const <AdPlacement, List<NativeAdItem>>{},
    this.isSyncing = false,
    this.lastSyncedAt,
    this.activeCatalogKeyId,
    this.loadedCatalogKeysCount = 0,
    this.authenticatedSession = false,
    this.isAdmin = false,
    this.affiliateAmazonTag,
    this.sdkAds = const SdkAdsRemoteConfig(),
    this.rewardedAdFreeUntil,
    this.errorMessage,
  });

  bool get hasActiveRewardedPass =>
      rewardedAdFreeUntil != null &&
      rewardedAdFreeUntil!.isAfter(DateTime.now().toUtc());

  bool get shouldShowAds => entitlement.shouldShowAds && !hasActiveRewardedPass;

  List<NativeAdItem> adsFor(AdPlacement placement) =>
      adsByPlacement[placement] ?? const <NativeAdItem>[];

  /// Seleciona o anúncio ideal via cascata:
  /// 1) Campanha específica para a obra -> 2) Afiliado Amazon contextual ->
  /// 3) Campanha geral rotacionada -> 4) House Ad (DaoStream Plus / Zaps).
  NativeAdItem? resolveAd({
    required AdPlacement placement,
    String? workSlug,
    String? workTitle,
    int rotationSeed = 0,
    bool allowHouseFallback = true,
  }) {
    if (!shouldShowAds) return null;
    return ContextualAdResolver.resolve(
      placement: placement,
      pool: adsFor(placement),
      workSlug: workSlug,
      workTitle: workTitle,
      affiliateAmazonTag: affiliateAmazonTag,
      rotationSeed: rotationSeed,
      allowHouseFallback: allowHouseFallback,
    );
  }

  MonetizationState copyWith({
    UserEntitlement? entitlement,
    Map<AdPlacement, List<NativeAdItem>>? adsByPlacement,
    bool? isSyncing,
    DateTime? lastSyncedAt,
    String? activeCatalogKeyId,
    int? loadedCatalogKeysCount,
    bool? authenticatedSession,
    bool? isAdmin,
    String? affiliateAmazonTag,
    bool clearAffiliateAmazonTag = false,
    SdkAdsRemoteConfig? sdkAds,
    DateTime? rewardedAdFreeUntil,
    bool clearRewardedAdFreeUntil = false,
    String? errorMessage,
    bool clearError = false,
  }) => MonetizationState(
    entitlement: entitlement ?? this.entitlement,
    adsByPlacement: adsByPlacement ?? this.adsByPlacement,
    isSyncing: isSyncing ?? this.isSyncing,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    activeCatalogKeyId: activeCatalogKeyId ?? this.activeCatalogKeyId,
    loadedCatalogKeysCount:
        loadedCatalogKeysCount ?? this.loadedCatalogKeysCount,
    authenticatedSession: authenticatedSession ?? this.authenticatedSession,
    isAdmin: isAdmin ?? this.isAdmin,
    affiliateAmazonTag: clearAffiliateAmazonTag
        ? null
        : (affiliateAmazonTag ?? this.affiliateAmazonTag),
    sdkAds: sdkAds ?? this.sdkAds,
    rewardedAdFreeUntil: clearRewardedAdFreeUntil
        ? null
        : (rewardedAdFreeUntil ?? this.rewardedAdFreeUntil),
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

/// Controlador central de Monetização Híbrida & Chaves do Catálogo:
/// - Sincroniza plano (`free` / `plus` / `pro`), `ads_enabled` e `catalog_keys`;
/// - Desliga imediatamente todos os anúncios quando o usuário é assinante;
/// - Carrega cards nativos/afiliados de forma não-intrusiva para usuários `free`.
class MonetizationController extends Notifier<MonetizationState> {
  bool _pendingResync = false;
  final InterstitialCooldownPolicy _interstitialPolicy =
      InterstitialCooldownPolicy();

  @override
  MonetizationState build() {
    final config = ref.watch(appConfigProvider);
    final keyRing = ref.read(catalogKeyRingProvider);
    return MonetizationState(
      entitlement: UserEntitlement(
        tier: PlanTier.free,
        adsEnabled: config.enableAds,
        source: 'local',
      ),
      activeCatalogKeyId: keyRing.activeKeyId,
      loadedCatalogKeysCount: keyRing.keyIds.length,
    );
  }

  /// Sincroniza sessão + chaves rotacionadas + anúncios nativos (se `adsEnabled`).
  ///
  /// Se outra sincronização já estiver em andamento (ex.: boot anônimo seguido
  /// imediatamente pela restauração do `AuthController`), agenda uma nova rodada
  /// assim que a atual terminar para garantir autenticação NIP-98.
  Future<void> syncSession() async {
    if (state.isSyncing) {
      _pendingResync = true;
      return;
    }
    final gateway = ref.read(gatewaySessionServiceProvider);
    final adsService = ref.read(adProvider);
    final keyRing = ref.read(catalogKeyRingProvider);
    final session = ref.read(authControllerProvider).value;
    final signer = session?.signer;

    state = state.copyWith(isSyncing: true, clearError: true);
    try {
      final result = await gateway.syncSession(signer: signer);
      var adsMap = const <AdPlacement, List<NativeAdItem>>{};

      if (result.entitlement.shouldShowAds) {
        final results = await Future.wait<List<NativeAdItem>>([
          adsService.fetchAds(placement: AdPlacement.feedInline),
          adsService.fetchAds(placement: AdPlacement.readerChapterEnd),
          adsService.fetchAds(placement: AdPlacement.catalogBanner),
        ]);
        adsMap = <AdPlacement, List<NativeAdItem>>{
          AdPlacement.feedInline: results[0],
          AdPlacement.readerChapterEnd: results[1],
          AdPlacement.catalogBanner: results[2],
        };
      }

      state = state.copyWith(
        entitlement: result.entitlement,
        adsByPlacement: adsMap,
        activeCatalogKeyId: result.activeCatalogKeyId ?? keyRing.activeKeyId,
        loadedCatalogKeysCount: keyRing.keyIds.length,
        authenticatedSession: signer != null,
        isAdmin: result.isAdmin,
        affiliateAmazonTag: result.affiliateAmazonTag,
        clearAffiliateAmazonTag: result.affiliateAmazonTag == null,
        sdkAds: result.sdkAds,
        isSyncing: false,
        lastSyncedAt: DateTime.now().toUtc(),
      );

      // Só inicializa SDK de anúncios (Start.io / Unity / Cascata) se: conta Free +
      // consentimento LGPD + kill-switch remoto ligado + plataforma Android configurada.
      final hasConsent = ref.read(appPreferencesProvider).hasAcceptedCurrentLegal;
      if (canUseSdkAds(hasLegalConsent: hasConsent)) {
        final cfg = ref.read(appConfigProvider);
        unawaited(
          activeSdkAdapter.configure(
            testMode:
                cfg.sdkAdsTestMode ||
                result.sdkAds.testMode ||
                cfg.environment != AppEnvironment.prod,
          ),
        );
      }

      if (result.loadedKeysCount > 0) {
        final store = ref.read(localEventStoreProvider);
        final reindexed = await store.reindexCatalogEventsChunked();
        if (reindexed > 0) {
          ref.invalidate(catalogWorksProvider);
        }
      }
    } catch (e) {
      ref.read(appLoggerProvider).warning(
        'MonetizationController',
        'Falha ao sincronizar sessão com o Gateway',
        error: e,
      );
      state = state.copyWith(
        isSyncing: false,
        loadedCatalogKeysCount: keyRing.keyIds.length,
        errorMessage: 'Não foi possível sincronizar seu plano agora.',
      );
    } finally {
      if (_pendingResync) {
        _pendingResync = false;
        unawaited(syncSession());
      }
    }
  }

  /// Registra impressão em background (sem rastrear usuário; ignorado para Plus/Pro).
  void trackImpression(NativeAdItem ad) {
    if (!state.shouldShowAds) return;
    unawaited(
      ref
          .read(gatewaySessionServiceProvider)
          .trackAdEvent(
            adId: ad.id,
            placement: ad.placement,
            eventType: 'impression',
          ),
    );
  }

  /// Registra clique em background (ignorado para Plus/Pro).
  void trackClick(NativeAdItem ad) {
    if (!state.shouldShowAds) return;
    unawaited(
      ref
          .read(gatewaySessionServiceProvider)
          .trackAdEvent(
            adId: ad.id,
            placement: ad.placement,
            eventType: 'click',
          ),
    );
  }

  /// Resolve o adaptador SDK efetivo para a configuração remota atual
  /// (`none`, `startio`, `unity` ou `auto` em cascata), preservando overrides em testes.
  ISdkAdAdapter get activeSdkAdapter {
    final requested = state.sdkAds.provider;
    if (requested == SdkAdProviderType.none) {
      return const NoOpSdkAdAdapter();
    }
    final registry = ref.read(sdkAdRegistryProvider);
    final injected = ref.read(sdkAdAdapterProvider);
    if (!identical(injected, registry.defaultAdapter)) {
      if (injected.isConfigured &&
          (injected.providerType == requested ||
              injected.providerType == SdkAdProviderType.auto ||
              requested == SdkAdProviderType.auto)) {
        return injected;
      }
      return const NoOpSdkAdAdapter();
    }
    return registry.resolve(requested);
  }

  /// Verifica se o SDK de anúncios (Start.io / Unity / Cascata) pode operar nesta sessão.
  /// Garante: 0 inicialização para Plus/Pro, respeito à LGPD e kill-switch remoto.
  bool canUseSdkAds({required bool hasLegalConsent}) {
    if (!state.shouldShowAds || !hasLegalConsent) return false;
    if (!state.sdkAds.isEnabled) return false;
    return activeSdkAdapter.isConfigured;
  }

  /// Registra conclusão de capítulo e exibe interstitial apenas se elegível pelo cooldown
  /// (mínimo N capítulos + mínimo M minutos desde o último).
  Future<bool> onChapterCompleted({DateTime? now}) async {
    final hasConsent = ref.read(appPreferencesProvider).hasAcceptedCurrentLegal;
    if (!canUseSdkAds(hasLegalConsent: hasConsent)) return false;

    final eligible = _interstitialPolicy.registerChapterAndCheckEligible(
      config: state.sdkAds,
      now: now,
    );
    if (!eligible) return false;

    final shown = await activeSdkAdapter.showInterstitial(
      placementTag: 'reader_chapter_end',
    );
    if (shown) {
      _interstitialPolicy.markShown(now: now);
    }
    return shown;
  }

  /// Pré-carrega o vídeo premiado em segundo plano quando o usuário abre a tela de Planos.
  Future<bool> preloadRewardedVideoIfEligible() async {
    final hasConsent = ref.read(appPreferencesProvider).hasAcceptedCurrentLegal;
    if (!canUseSdkAds(hasLegalConsent: hasConsent)) return false;
    return activeSdkAdapter.preloadRewardedVideo(
      placementTag: 'rewarded_ad_free_pass',
    );
  }

  /// Vídeo premiado voluntário: se o usuário completar o vídeo, concede passe
  /// temporário sem anúncios (padrão: 2h) em todo o aplicativo.
  Future<int?> watchRewardedForAdFreePass() async {
    final hasConsent = ref.read(appPreferencesProvider).hasAcceptedCurrentLegal;
    if (!canUseSdkAds(hasLegalConsent: hasConsent)) return null;

    final completed = await activeSdkAdapter.showRewardedVideo(
      placementTag: 'rewarded_ad_free_pass',
    );
    if (!completed) return null;

    final minutes = state.sdkAds.rewardedAdFreeMinutes;
    state = state.copyWith(
      rewardedAdFreeUntil: DateTime.now().toUtc().add(
        Duration(minutes: minutes),
      ),
    );
    return minutes;
  }

  /// Permite testes/preview ou atualização otimista de plano.
  void applyEntitlement(UserEntitlement entitlement) {
    state = state.copyWith(
      entitlement: entitlement,
      adsByPlacement: entitlement.shouldShowAds ? state.adsByPlacement : const {},
    );
  }
}

final monetizationControllerProvider =
    NotifierProvider<MonetizationController, MonetizationState>(
      MonetizationController.new,
    );

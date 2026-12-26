import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/crypto/catalog_envelope_crypto.dart';
import 'package:daostream/data/services/gateway_session_service.dart';
import 'package:daostream/data/services/sdk_ad_service.dart';
import 'package:daostream/domain/entities/monetization.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/monetization_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubSdkAdapter implements ISdkAdAdapter {
  @override
  final SdkAdProviderType providerType;
  @override
  bool get isConfigured => true;
  @override
  bool get isSupportedOnPlatform => true;

  bool rewardedResult;
  bool interstitialResult;
  bool bannerAvailable;
  int configureCalls = 0;
  int preloadCalls = 0;
  int rewardedCalls = 0;
  int interstitialCalls = 0;

  _StubSdkAdapter({
    required this.providerType,
    this.rewardedResult = true,
    this.interstitialResult = true,
    this.bannerAvailable = true,
  });

  @override
  Future<void> configure({required bool testMode}) async {
    configureCalls++;
  }

  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) {
    if (!isConfigured || !bannerAvailable) return null;
    return SizedBox(key: ValueKey<String>('banner_${providerType.name}'));
  }

  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async {
    preloadCalls++;
    return rewardedResult;
  }

  @override
  Future<bool> showInterstitial({required String placementTag}) async {
    interstitialCalls++;
    return interstitialResult;
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async {
    rewardedCalls++;
    return rewardedResult;
  }
}

class _StubGatewaySessionService extends GatewaySessionService {
  final GatewaySessionResult result;

  _StubGatewaySessionService(this.result)
    : super(
        config: AppConfig.fromValues(envName: 'dev', gatewayApiUrl: 'none'),
        keyRing: CatalogKeyRing(),
      );

  @override
  Future<GatewaySessionResult> syncSession({NostrSigner? signer}) async =>
      result;
}

void main() {
  group('WaterfallSdkAdAdapter & SdkAdAdapterRegistry', () {
    test(
      'falls back from Start.io to Unity Ads when Start.io returns false (204 No Fill)',
      () async {
        final startio = _StubSdkAdapter(
          providerType: SdkAdProviderType.startio,
          rewardedResult: false,
          interstitialResult: false,
          bannerAvailable: false,
        );
        final unity = _StubSdkAdapter(
          providerType: SdkAdProviderType.unity,
          rewardedResult: true,
          interstitialResult: true,
          bannerAvailable: true,
        );

        final waterfall = WaterfallSdkAdAdapter([startio, unity]);
        expect(waterfall.isConfigured, isTrue);
        expect(waterfall.providerType, SdkAdProviderType.auto);

        await waterfall.configure(testMode: true);
        expect(startio.configureCalls, 1);
        expect(unity.configureCalls, 1);

        // Preload dispara em ambos em paralelo
        final preloaded = await waterfall.preloadRewardedVideo(
          placementTag: 'rewarded_ad_free_pass',
        );
        expect(preloaded, isTrue);
        expect(startio.preloadCalls, 1);
        expect(unity.preloadCalls, 1);

        // Rewarded: Start.io falha (204) -> cai automaticamente para Unity!
        final rewarded = await waterfall.showRewardedVideo(
          placementTag: 'rewarded_ad_free_pass',
        );
        expect(rewarded, isTrue);
        expect(startio.rewardedCalls, 1);
        expect(unity.rewardedCalls, 1);

        // Interstitial: Start.io falha -> cai para Unity
        final inter = await waterfall.showInterstitial(
          placementTag: 'reader_chapter_end',
        );
        expect(inter, isTrue);
        expect(startio.interstitialCalls, 1);
        expect(unity.interstitialCalls, 1);

        // Banner: Start.io sem banner -> retorna banner do Unity
        final banner = waterfall.buildBannerWidget(
          placementTag: 'catalog_banner',
        );
        expect(banner?.key, const ValueKey<String>('banner_unity'));
      },
    );

    test(
      'stops at primary adapter when Start.io succeeds without invoking Unity',
      () async {
        final startio = _StubSdkAdapter(
          providerType: SdkAdProviderType.startio,
          rewardedResult: true,
        );
        final unity = _StubSdkAdapter(
          providerType: SdkAdProviderType.unity,
          rewardedResult: true,
        );

        final waterfall = WaterfallSdkAdAdapter([startio, unity]);
        final rewarded = await waterfall.showRewardedVideo(
          placementTag: 'rewarded_ad_free_pass',
        );
        expect(rewarded, isTrue);
        expect(startio.rewardedCalls, 1);
        expect(unity.rewardedCalls, 0);
      },
    );

    test('SdkAdAdapterRegistry resolves none, startio, unity and auto cleanly', () {
      final startio = _StubSdkAdapter(providerType: SdkAdProviderType.startio);
      final unity = _StubSdkAdapter(providerType: SdkAdProviderType.unity);
      final registry = SdkAdAdapterRegistry(startio: startio, unity: unity);

      expect(registry.resolve(SdkAdProviderType.none), isA<NoOpSdkAdAdapter>());
      expect(registry.resolve(SdkAdProviderType.startio), same(startio));
      expect(registry.resolve(SdkAdProviderType.unity), same(unity));
      expect(
        registry.resolve(SdkAdProviderType.auto),
        isA<WaterfallSdkAdAdapter>(),
      );
    });
  });

  group('MonetizationController dynamic provider & auto failover', () {
    test(
      'grants 120m ad-free pass via auto failover (Start.io 204 -> Unity) for Free consented user, and stays off for Plus',
      () async {
        final startio = _StubSdkAdapter(
          providerType: SdkAdProviderType.startio,
          rewardedResult: false,
        );
        final unity = _StubSdkAdapter(
          providerType: SdkAdProviderType.unity,
          rewardedResult: true,
        );
        final registry = SdkAdAdapterRegistry(startio: startio, unity: unity);

        final gateway = _StubGatewaySessionService(
          const GatewaySessionResult(
            entitlement: UserEntitlement(tier: PlanTier.free, adsEnabled: true),
            sdkAds: SdkAdsRemoteConfig(
              provider: SdkAdProviderType.auto,
              rewardedAdFreeMinutes: 120,
            ),
          ),
        );

        final container = ProviderContainer(
          overrides: [
            sdkAdRegistryProvider.overrideWithValue(registry),
            gatewaySessionServiceProvider.overrideWithValue(gateway),
          ],
        );
        addTearDown(container.dispose);

        await container
            .read(appPreferencesProvider.notifier)
            .acceptLegalPolicies();
        await container
            .read(monetizationControllerProvider.notifier)
            .syncSession();

        final minutes = await container
            .read(monetizationControllerProvider.notifier)
            .watchRewardedForAdFreePass();
        expect(minutes, 120);
        expect(startio.rewardedCalls, 1);
        expect(unity.rewardedCalls, 1);
        expect(
          container.read(monetizationControllerProvider).hasActiveRewardedPass,
          isTrue,
        );
        expect(
          container.read(monetizationControllerProvider).shouldShowAds,
          isFalse,
        );

        // Plus subscriber: SDK nunca opera
        container
            .read(monetizationControllerProvider.notifier)
            .applyEntitlement(
              const UserEntitlement(tier: PlanTier.plus, adsEnabled: false),
            );
        expect(
          container
              .read(monetizationControllerProvider.notifier)
              .canUseSdkAds(hasLegalConsent: true),
          isFalse,
        );
      },
    );
  });
}

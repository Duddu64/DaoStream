import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/services/sdk_ad_service.dart';
import 'package:daostream/domain/entities/legal_policy.dart';
import 'package:daostream/domain/entities/monetization.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/monetization_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/plans_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemPersistence implements ICachePersistence {
  String? _raw;
  @override
  Future<void> deleteSnapshot() async => _raw = null;
  @override
  Future<String?> readSnapshot() async => _raw;
  @override
  Future<int> snapshotSizeBytes() async => _raw?.length ?? 0;
  @override
  Future<void> writeSnapshot(String jsonPayload) async => _raw = jsonPayload;
}

class _SignedOutAuth extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

class _FakeStartIoAdapter implements ISdkAdAdapter {
  int interstitialCalls = 0;
  int preloadRewardedCalls = 0;
  int rewardedCalls = 0;
  bool interstitialResult = true;
  bool rewardedResult = true;
  bool? lastConfiguredTestMode;

  @override
  SdkAdProviderType get providerType => SdkAdProviderType.startio;

  @override
  bool get isSupportedOnPlatform => true;

  @override
  bool get isConfigured => true;

  @override
  Future<void> configure({required bool testMode}) async {
    lastConfiguredTestMode = testMode;
  }

  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) => Text('SDK-BANNER-$placementTag');

  @override
  Future<bool> showInterstitial({required String placementTag}) async {
    interstitialCalls++;
    return interstitialResult;
  }

  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async {
    preloadRewardedCalls++;
    return true;
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async {
    rewardedCalls++;
    return rewardedResult;
  }
}

void main() {
  test(
    'InterstitialCooldownPolicy enforces BOTH chapter count and time cooldown',
    () {
      final policy = InterstitialCooldownPolicy();
      const cfg = SdkAdsRemoteConfig(
        provider: SdkAdProviderType.startio,
        interstitialCooldownMin: 10,
        chaptersPerInterstitial: 3,
      );
      final t0 = DateTime.utc(2026, 12, 22, 12, 0);

      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t0), isFalse);
      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t0), isFalse);
      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t0), isTrue);
      policy.markShown(now: t0);

      // Mesmo após mais 3 capítulos em 5 minutos, cooldown de 10 min bloqueia
      final t5 = t0.add(const Duration(minutes: 5));
      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t5), isFalse);
      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t5), isFalse);
      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t5), isFalse);

      // Após 11 minutos, volta a liberar
      final t11 = t0.add(const Duration(minutes: 11));
      expect(policy.registerChapterAndCheckEligible(config: cfg, now: t11), isTrue);
    },
  );

  test(
    'MonetizationController gates Start.io SDK on LGPD consent, Plus/Pro tier and remote kill-switch',
    () async {
      final fakeSdk = _FakeStartIoAdapter();
      final container = ProviderContainer(
        overrides: [
          sdkAdAdapterProvider.overrideWithValue(fakeSdk),
          appPreferencesPersistenceProvider.overrideWithValue(_MemPersistence()),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(monetizationControllerProvider.notifier);

      // 1) Kill-switch remoto desligado (default = none) -> bloqueado
      expect(ctrl.canUseSdkAds(hasLegalConsent: true), isFalse);

      // 2) Ativa Start.io remotamente, mas sem aceite LGPD -> bloqueado
      ctrl.state = ctrl.state.copyWith(
        sdkAds: const SdkAdsRemoteConfig(
          provider: SdkAdProviderType.startio,
          chaptersPerInterstitial: 1,
          interstitialCooldownMin: 10,
          rewardedAdFreeMinutes: 120,
        ),
      );
      expect(ctrl.canUseSdkAds(hasLegalConsent: false), isFalse);
      expect(await ctrl.onChapterCompleted(), isFalse);
      expect(fakeSdk.interstitialCalls, 0);

      // 3) Aceita Política LGPD -> libera SDK para conta Free
      await container
          .read(appPreferencesProvider.notifier)
          .acceptLegalPolicies(version: LegalPolicies.currentVersion);
      expect(ctrl.canUseSdkAds(hasLegalConsent: true), isTrue);
      expect(await ctrl.onChapterCompleted(), isTrue);
      expect(fakeSdk.interstitialCalls, 1);

      // 4) Upgrade para DaoStream Plus -> bloqueia SDK imediatamente
      ctrl.applyEntitlement(
        const UserEntitlement(tier: PlanTier.plus, adsEnabled: false),
      );
      expect(ctrl.canUseSdkAds(hasLegalConsent: true), isFalse);
      expect(await ctrl.onChapterCompleted(), isFalse);
      expect(fakeSdk.interstitialCalls, 1);
    },
  );

  testWidgets(
    'PlansScreen shows voluntary Rewarded Video button and grants 2h ad-free pass',
    (tester) async {
      final fakeSdk = _FakeStartIoAdapter();
      final persistence = _MemPersistence();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sdkAdAdapterProvider.overrideWithValue(fakeSdk),
            appPreferencesPersistenceProvider.overrideWithValue(persistence),
            authControllerProvider.overrideWith(_SignedOutAuth.new),
          ],
          child: const MaterialApp(home: PlansScreen()),
        ),
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(PlansScreen)),
      );
      await container.read(appPreferencesProvider.notifier).acceptLegalPolicies();
      container.read(monetizationControllerProvider.notifier).state = container
          .read(monetizationControllerProvider)
          .copyWith(
            sdkAds: const SdkAdsRemoteConfig(
              provider: SdkAdProviderType.startio,
              rewardedAdFreeMinutes: 120,
            ),
          );
      await tester.pumpAndSettle();

      final rewardedBtn = find.text('Assistir vídeo curto (120 min sem anúncios)');
      await tester.scrollUntilVisible(rewardedBtn, 250);
      await tester.ensureVisible(rewardedBtn);
      await tester.pumpAndSettle();
      expect(rewardedBtn, findsOneWidget);

      await tester.tap(rewardedBtn);
      await tester.pumpAndSettle();

      expect(fakeSdk.rewardedCalls, 1);
      final st = container.read(monetizationControllerProvider);
      expect(st.hasActiveRewardedPass, isTrue);
      expect(st.shouldShowAds, isFalse);
      expect(find.text('Passe temporário sem anúncios ativo'), findsOneWidget);
    },
  );
}

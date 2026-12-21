import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../data/services/gateway_session_service.dart';
import '../../domain/entities/monetization.dart';
import 'auth_controller.dart';
import 'catalog_controller.dart';

class MonetizationState {
  final UserEntitlement entitlement;
  final Map<AdPlacement, List<NativeAdItem>> adsByPlacement;
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? activeCatalogKeyId;
  final int loadedCatalogKeysCount;
  final bool authenticatedSession;
  final String? errorMessage;

  const MonetizationState({
    this.entitlement = const UserEntitlement(),
    this.adsByPlacement = const <AdPlacement, List<NativeAdItem>>{},
    this.isSyncing = false,
    this.lastSyncedAt,
    this.activeCatalogKeyId,
    this.loadedCatalogKeysCount = 0,
    this.authenticatedSession = false,
    this.errorMessage,
  });

  bool get shouldShowAds => entitlement.shouldShowAds;

  List<NativeAdItem> adsFor(AdPlacement placement) =>
      adsByPlacement[placement] ?? const <NativeAdItem>[];

  MonetizationState copyWith({
    UserEntitlement? entitlement,
    Map<AdPlacement, List<NativeAdItem>>? adsByPlacement,
    bool? isSyncing,
    DateTime? lastSyncedAt,
    String? activeCatalogKeyId,
    int? loadedCatalogKeysCount,
    bool? authenticatedSession,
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
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

/// Controlador central de Monetização Híbrida & Chaves do Catálogo:
/// - Sincroniza plano (`free` / `plus` / `pro`), `ads_enabled` e `catalog_keys`;
/// - Desliga imediatamente todos os anúncios quando o usuário é assinante;
/// - Carrega cards nativos/afiliados de forma não-intrusiva para usuários `free`.
class MonetizationController extends Notifier<MonetizationState> {
  bool _pendingResync = false;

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
        final feedAds = await adsService.fetchAds(
          placement: AdPlacement.feedInline,
        );
        final readerAds = await adsService.fetchAds(
          placement: AdPlacement.readerChapterEnd,
        );
        adsMap = <AdPlacement, List<NativeAdItem>>{
          AdPlacement.feedInline: feedAds,
          AdPlacement.readerChapterEnd: readerAds,
        };
      }

      state = state.copyWith(
        entitlement: result.entitlement,
        adsByPlacement: adsMap,
        activeCatalogKeyId: result.activeCatalogKeyId ?? keyRing.activeKeyId,
        loadedCatalogKeysCount: keyRing.keyIds.length,
        authenticatedSession: signer != null,
        isSyncing: false,
        lastSyncedAt: DateTime.now().toUtc(),
      );

      if (result.loadedKeysCount > 0) {
        ref.read(localEventStoreProvider).reindexCatalogEvents();
        ref.invalidate(catalogWorksProvider);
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

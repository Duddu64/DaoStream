import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/external_url_launcher.dart';
import '../../data/services/sdk_ad_service.dart';
import '../../domain/entities/monetization.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/preferences_controller.dart';
import '../screens/plans_screen.dart';
import '../screens/support_creators_screen.dart';

/// Card patrocinado / afiliado / House Ad não-intrusivo exibido apenas para
/// contas no plano gratuito (`entitlement.shouldShowAds == true`).
///
/// Registra impressões (1x por sessão) e cliques de forma agregada/privada no
/// Gateway (`/v1/ads/track`) e suporta House Ads internos (`open_plans` /
/// `open_support_creators`) sem sair do aplicativo.
class NativeAdCard extends ConsumerStatefulWidget {
  final NativeAdItem ad;
  final bool compact;

  const NativeAdCard({super.key, required this.ad, this.compact = false});

  @override
  ConsumerState<NativeAdCard> createState() => _NativeAdCardState();
}

class _NativeAdCardState extends ConsumerState<NativeAdCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(monetizationControllerProvider.notifier)
          .trackImpression(widget.ad);
    });
  }

  @override
  void didUpdateWidget(covariant NativeAdCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ad.id != widget.ad.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref
            .read(monetizationControllerProvider.notifier)
            .trackImpression(widget.ad);
      });
    }
  }

  Future<void> _handleCtaTap() async {
    final ad = widget.ad;
    ref.read(monetizationControllerProvider.notifier).trackClick(ad);

    if (ad.internalAction == NativeAdItem.actionOpenPlans) {
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const PlansScreen()));
      return;
    }

    if (ad.internalAction == NativeAdItem.actionOpenSupportCreators) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SupportCreatorsScreen()),
      );
      return;
    }

    if (ad.targetUrl.isNotEmpty) {
      await ref.read(safeUrlLauncherProvider)(ad.targetUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ad = widget.ad;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    if (widget.compact) {
      return Card(
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _handleCtaTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    ad.badgeText,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        ad.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (ad.subtitle.isNotEmpty)
                        Text(
                          ad.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _handleCtaTap,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(ad.ctaLabel),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    ad.badgeText,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ad.sponsorName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (ad.internalAction != NativeAdItem.actionOpenPlans)
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PlansScreen(),
                        ),
                      );
                    },
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                    child: const Text('Remover anúncios'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              ad.title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (ad.subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                ad.subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
            if (ad.imageUrl != null && ad.imageUrl!.isNotEmpty) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Image.network(
                    ad.imageUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: _handleCtaTap,
                icon: Icon(
                  ad.isInternalHouseAd
                      ? Icons.arrow_forward_rounded
                      : Icons.open_in_new,
                  size: 15,
                ),
                label: Text(ad.ctaLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Banner SDK (Start.io / Unity) exibido apenas para contas Free com
/// consentimento LGPD e kill-switch remoto ativo no Gateway.
class SdkBannerAdSlot extends ConsumerWidget {
  final String placementTag;

  const SdkBannerAdSlot({super.key, required this.placementTag});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(monetizationControllerProvider);
    final hasConsent = ref.watch(
      appPreferencesProvider.select((p) => p.hasAcceptedCurrentLegal),
    );
    final notifier = ref.read(monetizationControllerProvider.notifier);
    if (!notifier.canUseSdkAds(hasLegalConsent: hasConsent)) {
      return const SizedBox.shrink();
    }
    final widget = ref
        .read(sdkAdAdapterProvider)
        .buildBannerWidget(placementTag: placementTag);
    if (widget == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: widget,
    );
  }
}

/// Banner exibido exclusivamente no final do capítulo (nunca durante a leitura),
/// usando cascata contextual: campanha da obra -> afiliado Amazon -> campanha
/// geral rotacionada -> SDK Banner / House Ad. Oculto 100% para Plus/Pro.
class ReaderEndAdBanner extends ConsumerWidget {
  final String? workSlug;
  final String? workTitle;
  final int rotationSeed;

  const ReaderEndAdBanner({
    super.key,
    this.workSlug,
    this.workTitle,
    this.rotationSeed = 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final monetization = ref.watch(monetizationControllerProvider);
    if (!monetization.shouldShowAds) return const SizedBox.shrink();

    final hasConsent = ref.watch(
      appPreferencesProvider.select((p) => p.hasAcceptedCurrentLegal),
    );
    final sdkActive = ref
        .read(monetizationControllerProvider.notifier)
        .canUseSdkAds(hasLegalConsent: hasConsent);

    final hasSynced = monetization.lastSyncedAt != null;
    final ad = monetization.resolveAd(
      placement: AdPlacement.readerChapterEnd,
      workSlug: workSlug,
      workTitle: workTitle,
      rotationSeed: rotationSeed,
      allowHouseFallback: hasSynced && !sdkActive,
    );

    if (ad == null && !sdkActive) return const SizedBox.shrink();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (ad != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: NativeAdCard(ad: ad),
          ),
        if (sdkActive && (ad == null || ad.isInternalHouseAd))
          const SdkBannerAdSlot(placementTag: 'reader_chapter_end'),
      ],
    );
  }
}

/// Faixa contextual discreta na tela de Detalhes da Obra para edição física /
/// afiliado específico da obra. Só aparece para contas Free quando há campanha
/// dedicada à obra ou tag Amazon Associados ativa no Gateway.
class WorkDetailAffiliateCard extends ConsumerWidget {
  final String workSlug;
  final String workTitle;

  const WorkDetailAffiliateCard({
    super.key,
    required this.workSlug,
    required this.workTitle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final monetization = ref.watch(monetizationControllerProvider);
    if (!monetization.shouldShowAds) return const SizedBox.shrink();

    final pool = monetization.adsFor(AdPlacement.catalogBanner);
    final normSlug = workSlug.trim().toLowerCase();
    NativeAdItem? selected;

    for (final item in pool) {
      if (!item.isInternalHouseAd && item.workTag == normSlug) {
        selected = item;
        break;
      }
    }

    selected ??= ContextualAdResolver.buildContextualAmazonAd(
      workTitle: workTitle,
      workSlug: normSlug,
      placement: AdPlacement.catalogBanner,
      affiliateAmazonTag: monetization.affiliateAmazonTag,
    );

    if (selected == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: NativeAdCard(ad: selected, compact: true),
    );
  }
}

/// Banner compacto opcional no topo do catálogo Explorar (`catalog_banner`),
/// exibido somente para usuários Free quando há campanha carregada.
class CatalogBannerAdSlot extends ConsumerWidget {
  const CatalogBannerAdSlot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final monetization = ref.watch(monetizationControllerProvider);
    if (!monetization.shouldShowAds) return const SizedBox.shrink();

    final ads = monetization.adsFor(AdPlacement.catalogBanner);
    if (ads.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: SdkBannerAdSlot(placementTag: 'catalog_banner'),
      );
    }

    final seed = DateTime.now().minute;
    final ad = ads[seed % ads.length];

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: NativeAdCard(ad: ad, compact: true),
    );
  }
}

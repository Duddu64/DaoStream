import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/external_url_launcher.dart';
import '../../domain/entities/monetization.dart';
import '../controllers/monetization_controller.dart';
import '../screens/plans_screen.dart';

/// Card patrocinado / afiliado não-intrusivo exibido no Feed apenas para
/// contas no plano gratuito (`entitlement.shouldShowAds == true`).
class NativeAdCard extends ConsumerWidget {
  final NativeAdItem ad;

  const NativeAdCard({super.key, required this.ad});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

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
                onPressed: () async {
                  await ref.read(safeUrlLauncherProvider)(ad.targetUrl);
                },
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text(ad.ctaLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Banner compacto exibido exclusivamente no final do capítulo (nunca durante
/// a leitura), ocultado automaticamente para assinantes Plus/Pro.
class ReaderEndAdBanner extends ConsumerWidget {
  const ReaderEndAdBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final monetization = ref.watch(monetizationControllerProvider);
    if (!monetization.shouldShowAds) return const SizedBox.shrink();

    final ads = monetization.adsFor(AdPlacement.readerChapterEnd);
    if (ads.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: NativeAdCard(ad: ads.first),
    );
  }
}

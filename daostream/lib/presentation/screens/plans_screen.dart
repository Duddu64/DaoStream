import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../data/services/external_url_launcher.dart';
import '../../data/services/gateway_session_service.dart';
import '../../domain/entities/monetization.dart';
import '../controllers/auth_controller.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/preferences_controller.dart';
import 'support_creators_screen.dart';

/// Tela de Planos & Remoção de Anúncios (DaoStream Plus / Pro).
class PlansScreen extends ConsumerStatefulWidget {
  const PlansScreen({super.key});

  @override
  ConsumerState<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends ConsumerState<PlansScreen> {
  bool _openingCheckout = false;
  bool _loadingRewarded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(monetizationControllerProvider.notifier)
          .preloadRewardedVideoIfEligible();
    });
  }

  Future<void> _watchRewardedPass() async {
    setState(() => _loadingRewarded = true);
    try {
      final minutes = await ref
          .read(monetizationControllerProvider.notifier)
          .watchRewardedForAdFreePass();
      if (!mounted) return;
      if (minutes != null && minutes > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Passe ativado! Você ganhou $minutes minutos sem anúncios.',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Vídeo premiado indisponível no momento. Tente novamente mais tarde.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingRewarded = false);
    }
  }

  Future<void> _startCheckout(PlanTier tier) async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated || session.pubKeyHex == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Conecte sua identidade NOSTR na aba Perfil antes de assinar para vincular o plano à sua conta.',
          ),
        ),
      );
      return;
    }

    final gateway = ref.read(gatewaySessionServiceProvider);
    if (!gateway.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Gateway de pagamentos ainda não configurado neste build (defina GATEWAY_API_URL no Cloudflare Worker).',
          ),
        ),
      );
      return;
    }

    setState(() => _openingCheckout = true);
    try {
      final url = await gateway.createCheckoutUrl(
        tier: tier,
        pubKeyHex: session.pubKeyHex!,
        signer: session.signer,
      );
      if (!mounted) return;
      if (url == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível gerar o link de pagamento agora.'),
          ),
        );
        return;
      }
      await ref.read(safeUrlLauncherProvider)(url);
    } finally {
      if (mounted) setState(() => _openingCheckout = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final monetization = ref.watch(monetizationControllerProvider);
    final hasConsent = ref.watch(
      appPreferencesProvider.select((p) => p.hasAcceptedCurrentLegal),
    );
    final canWatchRewarded = ref
        .read(monetizationControllerProvider.notifier)
        .canUseSdkAds(hasLegalConsent: hasConsent);
    final auth = ref.watch(authControllerProvider).value;
    final currentTier = monetization.entitlement.tier;

    return Scaffold(
      appBar: AppBar(
        title: const Text('DaoStream Plus & Planos'),
        actions: [
          IconButton(
            tooltip: 'Sincronizar plano',
            icon: monetization.isSyncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            onPressed: monetization.isSyncing
                ? null
                : () => ref
                      .read(monetizationControllerProvider.notifier)
                      .syncSession(),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: cs.primaryContainer.withValues(alpha: 0.45),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            currentTier == PlanTier.free
                                ? Icons.workspace_premium_outlined
                                : Icons.verified_rounded,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Plano atual: ${currentTier.displayName}',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Chip(
                            label: Text(
                              monetization.shouldShowAds
                                  ? 'Com anúncios'
                                  : 'Sem anúncios',
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        auth?.pubKeyHex != null
                            ? 'Conta vinculada: ${Nip19Helper.formatShortPubKey(auth!.pubKeyHex!)}'
                            : 'Entre com sua conta NOSTR para vincular sua assinatura em qualquer dispositivo.',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _PlanCard(
                tier: PlanTier.free,
                isCurrent: currentTier == PlanTier.free,
                features: const [
                  'Leitura completa e downloads offline ilimitados',
                  'Anúncios discretos no Feed e no fim de capítulo',
                  'Presets e pacotes de ícones no Theme Factory',
                ],
                onSelect: null,
              ),
              const SizedBox(height: 12),
              _PlanCard(
                tier: PlanTier.plus,
                highlighted: true,
                badge: 'Recomendado',
                isCurrent: currentTier == PlanTier.plus,
                isBusy: _openingCheckout,
                features: const [
                  'Zero anúncios em todo o aplicativo (Feed e Leitor)',
                  'Theme Factory completo: wallpaper customizado (galeria/URL)',
                  'Selo de Apoiador Plus exibido no seu perfil',
                  'Leitura e downloads offline sempre ilimitados',
                ],
                onSelect: currentTier == PlanTier.plus
                    ? null
                    : () => _startCheckout(PlanTier.plus),
              ),
              const SizedBox(height: 12),
              _PlanCard(
                tier: PlanTier.pro,
                isCurrent: currentTier == PlanTier.pro,
                isBusy: _openingCheckout,
                features: const [
                  'Todos os benefícios do DaoStream Plus',
                  'Maior limite de upload de mídia no Blossom para criadores',
                  'Acesso antecipado a recursos e chaves exclusivas da comunidade',
                  'Apoio direto à infraestrutura independente do DaoStream',
                ],
                onSelect: currentTier == PlanTier.pro
                    ? null
                    : () => _startCheckout(PlanTier.pro),
              ),
              if (monetization.hasActiveRewardedPass || canWatchRewarded) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.play_circle_outline_rounded,
                              color: cs.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                monetization.hasActiveRewardedPass
                                    ? 'Passe temporário sem anúncios ativo'
                                    : 'Prefere não assinar agora?',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          monetization.hasActiveRewardedPass
                              ? 'Todos os anúncios estão ocultos temporariamente nesta sessão.'
                              : 'Assista 1 vídeo curto voluntário e navegue ${monetization.sdkAds.rewardedAdFreeMinutes} min sem anúncios.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        if (!monetization.hasActiveRewardedPass) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.tonalIcon(
                              onPressed: _loadingRewarded
                                  ? null
                                  : _watchRewardedPass,
                              icon: _loadingRewarded
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.ondemand_video_outlined),
                              label: Text(
                                _loadingRewarded
                                    ? 'Carregando vídeo...'
                                    : 'Assistir vídeo curto (${monetization.sdkAds.rewardedAdFreeMinutes} min sem anúncios)',
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: monetization.isSyncing
                    ? null
                    : () async {
                        await ref
                            .read(monetizationControllerProvider.notifier)
                            .syncSession();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Status da assinatura verificado.'),
                          ),
                        );
                      },
                icon: const Icon(Icons.refresh),
                label: const Text('Já assinei — sincronizar meu plano'),
              ),
              const SizedBox(height: 14),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.bolt_rounded, color: Colors.amber),
                  title: const Text(
                    'Apoiar Criadores via Zaps (NIP-57)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Envie satoshis 100% direto para a carteira Lightning dos autores e tradutores.',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SupportCreatorsScreen(),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  final PlanTier tier;
  final bool isCurrent;
  final bool highlighted;
  final bool isBusy;
  final String? badge;
  final List<String> features;
  final VoidCallback? onSelect;

  const _PlanCard({
    required this.tier,
    required this.isCurrent,
    this.highlighted = false,
    this.isBusy = false,
    this.badge,
    required this.features,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: highlighted
            ? BorderSide(color: cs.primary, width: 1.6)
            : BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tier.displayName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (badge != null)
                  Chip(
                    label: Text(badge!),
                    backgroundColor: cs.primaryContainer,
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tier.monthlyPriceLabel,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: cs.primary,
              ),
            ),
            const SizedBox(height: 10),
            for (final feature in features)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      size: 16,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(feature, style: theme.textTheme.bodySmall),
                    ),
                  ],
                ),
              ),
            if (onSelect != null || isCurrent) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: highlighted
                    ? FilledButton.icon(
                        onPressed: isBusy ? null : onSelect,
                        icon: const Icon(Icons.bolt_rounded, size: 18),
                        label: Text(
                          isCurrent
                              ? 'Plano ativo'
                              : 'Assinar via Pix ou Cartão (Mercado Pago)',
                        ),
                      )
                    : OutlinedButton(
                        onPressed: isBusy ? null : onSelect,
                        child: Text(
                          isCurrent ? 'Plano ativo' : 'Escolher ${tier.displayName}',
                        ),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

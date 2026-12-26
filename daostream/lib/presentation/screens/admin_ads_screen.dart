import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/gateway_session_service.dart';
import '../../domain/entities/monetization.dart';
import '../controllers/auth_controller.dart';
import '../controllers/monetization_controller.dart';

/// Painel Administrativo de Monetização & Anúncios protegido por **NIP-98
/// (BIP-340 Schnorr)** no Cloudflare Worker (`ADMIN_PUBKEYS`).
///
/// Permite, direto do celular sem terminal/SQL:
/// - Visualizar KPIs (Assinantes ativos, Impressões 30d, Cliques 30d e CTR);
/// - Configurar sua tag Amazon Associados (`AFFILIATE_AMAZON_TAG`) e frequência no Feed;
/// - Criar, editar, pausar e excluir campanhas nativas / afiliados no D1.
class AdminAdsScreen extends ConsumerStatefulWidget {
  const AdminAdsScreen({super.key});

  @override
  ConsumerState<AdminAdsScreen> createState() => _AdminAdsScreenState();
}

class _AdminAdsScreenState extends ConsumerState<AdminAdsScreen> {
  final _amazonTagController = TextEditingController();
  final _frequencyController = TextEditingController();
  final _cooldownMinController = TextEditingController();
  final _chaptersPerIntController = TextEditingController();
  final _rewardedMinController = TextEditingController();
  SdkAdProviderType _sdkProvider = SdkAdProviderType.none;
  bool _sdkTestMode = false;

  AdminOverviewSnapshot? _overview;
  bool _loading = true;
  bool _savingSettings = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  @override
  void dispose() {
    _amazonTagController.dispose();
    _frequencyController.dispose();
    _cooldownMinController.dispose();
    _chaptersPerIntController.dispose();
    _rewardedMinController.dispose();
    super.dispose();
  }

  Future<void> _loadOverview() async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      setState(() {
        _loading = false;
        _error = 'Conecte sua conta NOSTR de administrador para acessar o painel.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final snapshot = await ref
          .read(gatewaySessionServiceProvider)
          .fetchAdminOverview(signer: session.signer!);
      if (!mounted) return;
      _amazonTagController.text = snapshot.affiliateAmazonTag;
      _frequencyController.text = '${snapshot.adFrequencyPosts}';
      _sdkProvider = snapshot.sdkAds.provider;
      _sdkTestMode = snapshot.sdkAds.testMode;
      _cooldownMinController.text = '${snapshot.sdkAds.interstitialCooldownMin}';
      _chaptersPerIntController.text =
          '${snapshot.sdkAds.chaptersPerInterstitial}';
      _rewardedMinController.text = '${snapshot.sdkAds.rewardedAdFreeMinutes}';
      setState(() {
        _overview = snapshot;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _saveSettings() async {
    final session = ref.read(authControllerProvider).value;
    if (session?.signer == null) return;
    final parsedFreq = int.tryParse(_frequencyController.text.trim()) ?? 6;
    final parsedCooldown =
        int.tryParse(_cooldownMinController.text.trim()) ?? 10;
    final parsedChaps =
        int.tryParse(_chaptersPerIntController.text.trim()) ?? 3;
    final parsedRewarded =
        int.tryParse(_rewardedMinController.text.trim()) ?? 120;
    setState(() => _savingSettings = true);
    try {
      await ref.read(gatewaySessionServiceProvider).updateAdminSettings(
        signer: session!.signer!,
        affiliateAmazonTag: _amazonTagController.text.trim(),
        adFrequencyPosts: parsedFreq.clamp(3, 30),
        sdkAdProvider: _sdkProvider,
        sdkTestMode: _sdkTestMode,
        sdkInterstitialCooldownMin: parsedCooldown.clamp(1, 120),
        sdkChaptersPerInterstitial: parsedChaps.clamp(1, 20),
        sdkRewardedAdFreeMinutes: parsedRewarded.clamp(15, 1440),
      );
      await ref.read(monetizationControllerProvider.notifier).syncSession();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Configurações de afiliado salvas no D1!')),
      );
      await _loadOverview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao salvar: $e')));
    } finally {
      if (mounted) setState(() => _savingSettings = false);
    }
  }

  Future<void> _toggleAdActive(AdminAdRecord ad, bool nextActive) async {
    final session = ref.read(authControllerProvider).value;
    if (session?.signer == null) return;
    try {
      await ref.read(gatewaySessionServiceProvider).upsertAdminAd(
        signer: session!.signer!,
        ad: ad.copyWith(active: nextActive),
      );
      await _loadOverview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao atualizar campanha: $e')));
    }
  }

  Future<void> _deleteAd(AdminAdRecord ad) async {
    final session = ref.read(authControllerProvider).value;
    if (session?.signer == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir campanha?'),
        content: Text('Deseja remover "${ad.title}" (${ad.id}) do D1?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await ref.read(gatewaySessionServiceProvider).deleteAdminAd(
        signer: session!.signer!,
        adId: ad.id,
      );
      await _loadOverview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao excluir: $e')));
    }
  }

  Future<void> _openCampaignEditor({AdminAdRecord? existing}) async {
    final session = ref.read(authControllerProvider).value;
    if (session?.signer == null) return;

    final saved = await showModalBottomSheet<AdminAdRecord>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AdminAdEditorSheet(existing: existing),
    );
    if (saved == null || !mounted) return;

    try {
      await ref.read(gatewaySessionServiceProvider).upsertAdminAd(
        signer: session!.signer!,
        ad: saved,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Campanha "${saved.title}" salva!')),
      );
      await _loadOverview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao salvar campanha: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final overview = _overview;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Painel Admin — Anúncios'),
        actions: [
          IconButton(
            tooltip: 'Atualizar métricas',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _loadOverview,
          ),
        ],
      ),
      floatingActionButton: overview != null
          ? FloatingActionButton.extended(
              onPressed: () => _openCampaignEditor(),
              icon: const Icon(Icons.add),
              label: const Text('Nova campanha'),
            )
          : null,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 42, color: cs.error),
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _loadOverview,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Tentar novamente'),
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                  children: [
                    // KPIs de 30 dias
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _KpiTile(
                          label: 'Assinantes ativos',
                          value: '${overview!.activeSubscribers}',
                          icon: Icons.workspace_premium_outlined,
                        ),
                        _KpiTile(
                          label: 'Impressões (30d)',
                          value: '${overview.totalImpressions30d}',
                          icon: Icons.visibility_outlined,
                        ),
                        _KpiTile(
                          label: 'Cliques (30d)',
                          value: '${overview.totalClicks30d}',
                          icon: Icons.touch_app_outlined,
                        ),
                        _KpiTile(
                          label: 'CTR médio',
                          value: '${overview.averageCtrPercent.toStringAsFixed(1)}%',
                          icon: Icons.trending_up_rounded,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Afiliado contextual automático
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Afiliado Contextual Automático',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Gera cards "Colecione [Obra] físico" automaticamente para todo o catálogo usando sua tag Amazon Associados.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _amazonTagController,
                              decoration: const InputDecoration(
                                labelText: 'Tag Amazon Associados (ex.: daostream-20)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _frequencyController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Frequência no Feed (a cada N posts, 3–30)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<SdkAdProviderType>(
                              initialValue: _sdkProvider,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Rede SDK Android (Kill-switch remoto)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: SdkAdProviderType.none,
                                  child: Text(
                                    'Desativado (apenas Nativos & Afiliados)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: SdkAdProviderType.auto,
                                  child: Text(
                                    'Automático (Start.io + fallback Unity)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: SdkAdProviderType.startio,
                                  child: Text(
                                    'Start.io (Apenas Start.io)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: SdkAdProviderType.unity,
                                  child: Text(
                                    'Unity Ads (Apenas Unity Ads)',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _sdkProvider = v);
                              },
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _chaptersPerIntController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Capítulos / Interstitial',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    controller: _cooldownMinController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Cooldown (min)',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _rewardedMinController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Passe Rewarded sem anúncios (minutos)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 6),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Modo de teste dos SDKs (anúncios fictícios)',
                              ),
                              subtitle: const Text(
                                'Ative apenas para validar o SDK sem gerar cliques inválidos; deixe desativado em produção.',
                              ),
                              value: _sdkTestMode,
                              onChanged: (v) =>
                                  setState(() => _sdkTestMode = v),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _savingSettings ? null : _saveSettings,
                                icon: _savingSettings
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.save_outlined, size: 18),
                                label: const Text('Salvar configurações'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Campanhas no D1 (${overview.ads.length})',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (overview.ads.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                            'Nenhuma campanha cadastrada ainda. Toque em "Nova campanha" para adicionar um afiliado ou patrocínio direto.',
                          ),
                        ),
                      )
                    else
                      for (final ad in overview.ads)
                        Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        ad.title,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                    Switch(
                                      value: ad.active,
                                      onChanged: (v) => _toggleAdActive(ad, v),
                                    ),
                                  ],
                                ),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    Chip(
                                      label: Text(ad.placement.wireName),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    Chip(
                                      label: Text(ad.badgeText),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    if (ad.workTag != null &&
                                        ad.workTag!.isNotEmpty)
                                      Chip(
                                        label: Text('obra: ${ad.workTag}'),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    Chip(
                                      label: Text(
                                        '${ad.impressions30d} imp • ${ad.clicks30d} cliques (${ad.ctrPercent.toStringAsFixed(1)}%)',
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton.icon(
                                      onPressed: () =>
                                          _openCampaignEditor(existing: ad),
                                      icon: const Icon(Icons.edit_outlined, size: 16),
                                      label: const Text('Editar'),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _deleteAd(ad),
                                      icon: Icon(
                                        Icons.delete_outline,
                                        size: 16,
                                        color: cs.error,
                                      ),
                                      label: Text(
                                        'Excluir',
                                        style: TextStyle(color: cs.error),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _KpiTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SizedBox(
      width: 168,
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: cs.primary),
              const SizedBox(height: 6),
              Text(
                value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdminAdEditorSheet extends StatefulWidget {
  final AdminAdRecord? existing;

  const _AdminAdEditorSheet({this.existing});

  @override
  State<_AdminAdEditorSheet> createState() => _AdminAdEditorSheetState();
}

class _AdminAdEditorSheetState extends State<_AdminAdEditorSheet> {
  late final TextEditingController _idCtrl;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _subtitleCtrl;
  late final TextEditingController _ctaCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _sponsorCtrl;
  late final TextEditingController _badgeCtrl;
  late final TextEditingController _workTagCtrl;
  late final TextEditingController _priorityCtrl;
  late AdPlacement _placement;
  late bool _active;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _idCtrl = TextEditingController(
      text: e?.id ?? 'ad-${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
    );
    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _subtitleCtrl = TextEditingController(text: e?.subtitle ?? '');
    _ctaCtrl = TextEditingController(text: e?.ctaLabel ?? 'Ver oferta');
    _urlCtrl = TextEditingController(text: e?.targetUrl ?? 'https://');
    _sponsorCtrl = TextEditingController(
      text: e?.sponsorName ?? 'Amazon Associados',
    );
    _badgeCtrl = TextEditingController(text: e?.badgeText ?? 'Afiliado');
    _workTagCtrl = TextEditingController(text: e?.workTag ?? '');
    _priorityCtrl = TextEditingController(text: '${e?.priority ?? 10}');
    _placement = e?.placement ?? AdPlacement.readerChapterEnd;
    _active = e?.active ?? true;
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _titleCtrl.dispose();
    _subtitleCtrl.dispose();
    _ctaCtrl.dispose();
    _urlCtrl.dispose();
    _sponsorCtrl.dispose();
    _badgeCtrl.dispose();
    _workTagCtrl.dispose();
    _priorityCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final id = _idCtrl.text.trim();
    final title = _titleCtrl.text.trim();
    final url = _urlCtrl.text.trim();
    if (id.isEmpty || title.isEmpty || !url.startsWith('https://')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Preencha ID, título e uma URL https:// válida.'),
        ),
      );
      return;
    }

    Navigator.of(context).pop(
      AdminAdRecord(
        id: id,
        placement: _placement,
        title: title,
        subtitle: _subtitleCtrl.text.trim(),
        ctaLabel: _ctaCtrl.text.trim().isEmpty
            ? 'Saiba mais'
            : _ctaCtrl.text.trim(),
        targetUrl: url,
        sponsorName: _sponsorCtrl.text.trim().isEmpty
            ? 'Parceiro'
            : _sponsorCtrl.text.trim(),
        badgeText: _badgeCtrl.text.trim().isEmpty
            ? 'Patrocinado'
            : _badgeCtrl.text.trim(),
        workTag: _workTagCtrl.text.trim().isEmpty
            ? null
            : _workTagCtrl.text.trim().toLowerCase(),
        priority: int.tryParse(_priorityCtrl.text.trim()) ?? 10,
        active: _active,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.existing == null ? 'Nova Campanha' : 'Editar Campanha',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _idCtrl,
              enabled: widget.existing == null,
              decoration: const InputDecoration(
                labelText: 'ID único (ex.: amz-solo-vol1)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<AdPlacement>(
              initialValue: _placement,
              decoration: const InputDecoration(
                labelText: 'Posicionamento',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: AdPlacement.readerChapterEnd,
                  child: Text('Fim do capítulo (reader_chapter_end)'),
                ),
                DropdownMenuItem(
                  value: AdPlacement.feedInline,
                  child: Text('Feed social (feed_inline)'),
                ),
                DropdownMenuItem(
                  value: AdPlacement.catalogBanner,
                  child: Text('Explorar / Detalhes (catalog_banner)'),
                ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _placement = v);
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Título do anúncio',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _subtitleCtrl,
              decoration: const InputDecoration(
                labelText: 'Subtítulo / descrição',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL de destino (https://...)',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctaCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Botão (CTA)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _badgeCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Selo (ex.: Afiliado)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sponsorCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Anunciante',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _workTagCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Slug da obra (opcional)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _priorityCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Prioridade',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Ativo'),
                    Switch(
                      value: _active,
                      onChanged: (v) => setState(() => _active = v),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submit,
                child: const Text('Salvar campanha'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

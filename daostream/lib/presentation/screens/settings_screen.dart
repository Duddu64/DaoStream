import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/observability/relay_telemetry.dart';
import '../../core/providers/network.dart';
import '../../data/services/chapter_page_resolver.dart';
import '../../data/services/local_notification_service.dart';
import '../../data/services/nip07_web_signer.dart';
import '../../data/services/nip55_android_signer.dart';
import '../../domain/entities/legal_policy.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/relay_status.dart';
import '../../l10n/l10n.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/theme_controller.dart';
import '../controllers/update_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/backup_portability_card.dart';
import '../widgets/edit_profile_sheet.dart';
import '../widgets/relay_manager_sheet.dart';
import '../widgets/report_content_sheet.dart';
import '../widgets/update_dialog.dart';
import 'admin_ads_screen.dart';
import 'diagnostics_screen.dart';
import 'downloads_screen.dart';
import 'legal_documents_screen.dart';
import 'plans_screen.dart';
import 'support_creators_screen.dart';
import 'theme_factory_screen.dart';

/// Central de Configurações técnicas do DaoStream:
/// identidade/chaves NOSTR (local, nsec, NIP-46 Bunker, NIP-55 Amber, NIP-07),
/// Theme Factory, filtro NSFW, relays NIP-65 & telemetria, e motor SQLite FTS5.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _nsecController = TextEditingController();
  final _bunkerController = TextEditingController();
  int _cacheSizeBytes = 0;

  @override
  void initState() {
    super.initState();
    _refreshCacheSize();
  }

  @override
  void dispose() {
    _nsecController.dispose();
    _bunkerController.dispose();
    super.dispose();
  }

  Future<void> _refreshCacheSize() async {
    final bytes = await ref
        .read(persistentLocalEventStoreProvider)
        .persistedSizeBytes();
    if (mounted) setState(() => _cacheSizeBytes = bytes);
  }

  Future<void> _flushCache() async {
    await ref.read(persistentLocalEventStoreProvider).flushNow();
    await _refreshCacheSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Snapshot do cache salvo com sucesso.')),
    );
  }

  Future<void> _clearCache() async {
    await ref.read(persistentLocalEventStoreProvider).clearAll();
    PaintingBinding.instance.imageCache.clear();
    await _refreshCacheSize();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Cache local e cache de imagens limpos.')),
    );
  }

  Future<void> _importNsec() async {
    final raw = _nsecController.text.trim();
    if (raw.isEmpty) return;

    await ref.read(authControllerProvider.notifier).importAccount(raw);
    _nsecController.clear();

    final state = ref.read(authControllerProvider);
    if (!mounted) return;
    if (state.hasError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao importar chave: ${state.error}')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Identidade NOSTR importada com sucesso.')),
      );
    }
  }

  Future<void> _connectBunker() async {
    final uri = _bunkerController.text.trim();
    if (uri.isEmpty) return;

    await ref.read(authControllerProvider.notifier).connectWithBunker(uri);
    _bunkerController.clear();

    final state = ref.read(authControllerProvider);
    if (!mounted) return;
    if (state.hasError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro no Bunker NIP-46: ${state.error}')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Conectado via Bunker NIP-46!')),
      );
    }
  }

  Future<void> _showBackupNsecDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Backup da chave privada (nsec)'),
        content: const Text(
          'Nunca compartilhe sua chave nsec com terceiros. '
          'Qualquer pessoa com acesso a ela tem controle total da sua conta NOSTR.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Entendi, exibir'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      final nsec = await ref
          .read(authControllerProvider.notifier)
          .exportNsecForBackup();
      if (!mounted) return;
      if (nsec == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nenhuma chave local encontrada.')),
        );
        return;
      }

      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Sua chave nsec1'),
          content: SelectableText(nsec),
          actions: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: nsec));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('nsec copiada para a área de transferência.'),
                  ),
                );
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copiar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao exportar backup: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final authAsync = ref.watch(authControllerProvider);
    final currentTheme = ref.watch(appThemeModeProvider);
    final themeConfig = ref.watch(daoThemeConfigProvider);
    final prefs = ref.watch(appPreferencesProvider);
    final config = ref.watch(appConfigProvider);
    final telemetry =
        ref.watch(relayTelemetryStreamProvider).value ??
        const RelayTelemetrySnapshot();

    final cacheKb = (_cacheSizeBytes / 1024).toStringAsFixed(1);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: authAsync.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (err, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Erro de autenticação: $err'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () =>
                              ref.invalidate(authControllerProvider),
                          child: const Text('Recarregar'),
                        ),
                      ],
                    ),
                    data: (session) {
                      if (!session.isAuthenticated) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Identidade NOSTR',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Crie uma chave local segura ou importe seu nsec1 para publicar posts, reviews e sincronizar sua biblioteca.',
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: () => ref
                                    .read(authControllerProvider.notifier)
                                    .createAccount(),
                                icon: const Icon(Icons.key_outlined),
                                label: const Text('Criar nova identidade NOSTR'),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _nsecController,
                              obscureText: true,
                              decoration: const InputDecoration(
                                labelText: 'Importar chave privada (nsec1...)',
                                hintText: 'nsec1...',
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                onPressed: _importNsec,
                                child: const Text('Importar conta'),
                              ),
                            ),
                            const Divider(height: 24),
                            TextField(
                              controller: _bunkerController,
                              decoration: const InputDecoration(
                                labelText: 'Conectar via Bunker (NIP-46)',
                                hintText: 'bunker://<pubkey>?relay=wss://...',
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _connectBunker,
                                icon: const Icon(Icons.link, size: 16),
                                label: const Text('Conectar Bunker remoto'),
                              ),
                            ),
                            if (isNip07ExtensionAvailable()) ...[
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.tonalIcon(
                                  onPressed: () => ref
                                      .read(authControllerProvider.notifier)
                                      .connectWithNip07(),
                                  icon: const Icon(Icons.extension_outlined),
                                  label: const Text('Entrar com extensão NIP-07'),
                                ),
                              ),
                            ],
                            FutureBuilder<bool>(
                              future: Nip55AndroidSigner.isAvailable(),
                              builder: (context, snap) {
                                if (snap.data != true) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: FilledButton.tonalIcon(
                                      onPressed: () => ref
                                          .read(authControllerProvider.notifier)
                                          .connectWithNip55Amber(),
                                      icon: const Icon(Icons.security_outlined),
                                      label: const Text(
                                        'Entrar com Amber (NIP-55 Android)',
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        );
                      }

                      final npub = session.npub ?? session.pubKeyHex!;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.verified_user_outlined),
                              const SizedBox(width: 8),
                              Text(
                                'Conta conectada',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            npub,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  final existing = ref
                                      .read(localEventStoreProvider)
                                      .getProfile(session.pubKeyHex!);
                                  showModalBottomSheet<bool>(
                                    context: context,
                                    isScrollControlled: true,
                                    showDragHandle: true,
                                    builder: (_) => EditProfileSheet(
                                      initialProfile: existing,
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: const Text('Editar perfil'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: npub));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('npub copiada!'),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('Copiar npub'),
                              ),
                              if (session.source == SignerSource.localVault)
                                OutlinedButton.icon(
                                  onPressed: _showBackupNsecDialog,
                                  icon: const Icon(
                                    Icons.shield_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Backup nsec'),
                                ),
                              TextButton.icon(
                                onPressed: () => ref
                                    .read(authControllerProvider.notifier)
                                    .logout(),
                                icon: const Icon(Icons.logout, size: 16),
                                label: const Text('Sair'),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.settingsThemeAppearance,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const ThemeFactoryScreen(),
                                ),
                              );
                            },
                            icon: Icon(
                              themeConfig.icons.themeFactory,
                              size: 16,
                            ),
                            label: Text(l10n.createThemeTitle),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: AppThemeMode.values.map((mode) {
                          return ChoiceChip(
                            label: Text(mode.label),
                            selected: currentTheme == mode,
                            onSelected: (_) => ref
                                .read(appThemeModeProvider.notifier)
                                .setThemeMode(mode),
                          );
                        }).toList(),
                      ),
                      const Divider(height: 20),
                      Text(
                        l10n.settingsLanguageTitle,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text(l10n.settingsLanguageSystem),
                            selected: prefs.localeCode == null,
                            onSelected: (_) => ref
                                .read(appPreferencesProvider.notifier)
                                .setLocaleCode(null),
                          ),
                          ChoiceChip(
                            label: Text(l10n.settingsLanguagePt),
                            selected: prefs.localeCode == 'pt',
                            onSelected: (_) => ref
                                .read(appPreferencesProvider.notifier)
                                .setLocaleCode('pt'),
                          ),
                          ChoiceChip(
                            label: Text(l10n.settingsLanguageEn),
                            selected: prefs.localeCode == 'en',
                            onSelected: (_) => ref
                                .read(appPreferencesProvider.notifier)
                                .setLocaleCode('en'),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.settingsIncludeNsfwTitle),
                        subtitle: Text(l10n.settingsIncludeNsfwSubtitle),
                        value: prefs.includeNsfw,
                        onChanged: (v) async {
                          if (v && !prefs.ageVerified18Plus) {
                            final confirmed =
                                await showAge18PlusConfirmationDialog(context);
                            if (!confirmed || !context.mounted) return;
                            await ref
                                .read(appPreferencesProvider.notifier)
                                .confirmAge18PlusAndEnableNsfw();
                            return;
                          }
                          await ref
                              .read(appPreferencesProvider.notifier)
                              .setIncludeNsfw(v);
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Notificações locais de novos capítulos',
                        ),
                        subtitle: const Text(
                          'Avisa no aparelho quando obras da sua biblioteca ganharem capítulos novos.',
                        ),
                        value: prefs.chapterNotificationsEnabled,
                        onChanged: (v) async {
                          await ref
                              .read(appPreferencesProvider.notifier)
                              .setChapterNotificationsEnabled(v);
                          if (v) {
                            await ref
                                .read(localNotificationServiceProvider)
                                .requestPermission();
                          }
                        },
                      ),
                      const Divider(height: 20),
                      Text(
                        'Reprodução automática de vídeos (Clipes)',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Somente Wi-Fi'),
                            selected: prefs.videoAutoplayMode == 'wifi',
                            onSelected: (_) => ref
                                .read(appPreferencesProvider.notifier)
                                .setVideoAutoplayMode('wifi'),
                          ),
                          ChoiceChip(
                            label: const Text('Sempre'),
                            selected: prefs.videoAutoplayMode == 'always',
                            onSelected: (_) => ref
                                .read(appPreferencesProvider.notifier)
                                .setVideoAutoplayMode('always'),
                          ),
                          ChoiceChip(
                            label: const Text('Desativado'),
                            selected: prefs.videoAutoplayMode == 'off',
                            onSelected: (_) => ref
                                .read(appPreferencesProvider.notifier)
                                .setVideoAutoplayMode('off'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              l10n.settingsRelaysHealthTitle,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Chip(
                            label: Text(config.environment.name.toUpperCase()),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Chip(
                            label: Text(
                              'Subs ativas: ${telemetry.activeSubscriptions}',
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          Chip(
                            label: Text(
                              'Aceitos: ${telemetry.totalEventsAccepted}',
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          Chip(
                            label: Text(
                              'Rejeitados: ${telemetry.totalEventsRejected}',
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final relayUrl in config.bootstrapRelays)
                        _RelayStatusTile(
                          url: relayUrl,
                          metrics: telemetry.relays[relayUrl],
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () {
                              showModalBottomSheet<bool>(
                                context: context,
                                isScrollControlled: true,
                                showDragHandle: true,
                                builder: (_) => const RelayManagerSheet(),
                              );
                            },
                            icon: const Icon(Icons.hub_outlined, size: 16),
                            label: Text(l10n.settingsManageRelays),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const DiagnosticsScreen(),
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.monitor_heart_outlined,
                              size: 16,
                            ),
                            label: Text(l10n.settingsDiagnosticsButton),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const _PluggableSourcesCard(),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.settingsCachePerformanceTitle,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Motor: ${ref.watch(persistentLocalEventStoreProvider).storageEngineLabel} • Em disco: $cacheKb KB • ImageCache: ${config.maxImageCacheBytes ~/ (1024 * 1024)} MB • Máx. largura: ${config.maxDecodedImageWidthPx}px',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _flushCache,
                            icon: const Icon(Icons.save_outlined, size: 16),
                            label: Text(l10n.settingsSaveSnapshot),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const DownloadsScreen(),
                                ),
                              );
                            },
                            icon: const Icon(
                              Icons.download_for_offline_outlined,
                              size: 16,
                            ),
                            label: Text(l10n.settingsOfflineDownloads),
                          ),
                          TextButton.icon(
                            onPressed: _clearCache,
                            icon: const Icon(Icons.delete_outline, size: 16),
                            label: Text(l10n.settingsClearCache),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const BackupPortabilityCard(),
              const SizedBox(height: 16),
              _AppUpdatesCard(repoName: config.updateGithubRepo),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: Icon(
                    Icons.workspace_premium_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text(
                    'DaoStream Plus & Remover Anúncios',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Compare planos Gratuito, Plus e Pro (Pix e Cartão via Mercado Pago)',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PlansScreen(),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.bolt_rounded, color: Colors.amber),
                  title: const Text(
                    'Apoiar Criadores via Zaps (NIP-57)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Envie Zaps Lightning diretamente para autores e tradutores da rede',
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
              if (ref.watch(monetizationControllerProvider).isAdmin) ...[
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.admin_panel_settings_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: const Text(
                      'Painel Admin — Anúncios & Afiliados',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      'Gerencie campanhas, tag Amazon Associados e métricas 30d (NIP-98)',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AdminAdsScreen(),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 12),
              const _LegalAndModerationCard(),
            ],
          ),
        ),
      ),
    );
  }
}

class _PluggableSourcesCard extends ConsumerWidget {
  const _PluggableSourcesCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final registry = ref.watch(chapterSourceRegistryProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.extension_outlined, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.settingsSourcesTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Chip(
                  label: Text(
                    '${registry.activeSources.length}/${registry.availableSources.length}',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            if (!registry.allowThirdPartySources) ...[
              const SizedBox(height: 8),
              Text(
                l10n.settingsSourcesThirdPartyDisabled,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            for (final source in registry.availableSources)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Row(
                  children: [
                    Flexible(child: Text(source.metadata.displayName)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: source.metadata.isThirdParty
                            ? cs.secondaryContainer
                            : cs.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        source.metadata.isThirdParty
                            ? l10n.settingsSourceThirdPartyBadge
                            : l10n.settingsSourceNativeBadge,
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  source.metadata.description,
                  style: theme.textTheme.bodySmall,
                ),
                value: registry.isSourceActive(source.metadata.id),
                onChanged: source.metadata.isThirdParty
                    ? (enabled) => ref
                          .read(appPreferencesProvider.notifier)
                          .setChapterSourceEnabled(source.metadata.id, enabled)
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _AppUpdatesCard extends ConsumerWidget {
  final String repoName;

  const _AppUpdatesCard({required this.repoName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(appUpdateControllerProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final statusText = switch (updateState.phase) {
      AppUpdatePhase.checking => 'Verificando novas versões...',
      AppUpdatePhase.available =>
        'Nova versão ${updateState.release?.version.display ?? ''} disponível!',
      AppUpdatePhase.downloading => 'Baixando atualização...',
      AppUpdatePhase.readyToInstall => 'Atualização baixada e pronta para instalar.',
      AppUpdatePhase.permissionRequired =>
        'Autorize "Instalar apps desconhecidos" para concluir.',
      AppUpdatePhase.upToDate => 'Você já está na versão mais recente.',
      AppUpdatePhase.error =>
        updateState.errorMessage ?? 'Erro ao verificar atualizações.',
      AppUpdatePhase.idle => 'Canal de releases: github.com/$repoName',
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.system_update_rounded, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.settingsUpdatesTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Chip(
                  label: Text(updateState.installedVersion.display),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              statusText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: updateState.phase == AppUpdatePhase.available
                    ? cs.primary
                    : updateState.phase == AppUpdatePhase.error
                    ? cs.error
                    : cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: updateState.isBusy
                      ? null
                      : () async {
                          await ref
                              .read(appUpdateControllerProvider.notifier)
                              .checkForUpdates(silent: false);
                          if (!context.mounted) return;
                          final latest = ref.read(appUpdateControllerProvider);
                          if (latest.phase == AppUpdatePhase.available &&
                              latest.release != null) {
                            await showDialog<void>(
                              context: context,
                              builder: (_) => const UpdateDialog(),
                            );
                          }
                        },
                  icon: updateState.phase == AppUpdatePhase.checking
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 16),
                  label: Text(context.l10n.settingsCheckUpdates),
                ),
                if (updateState.release != null &&
                    (updateState.phase == AppUpdatePhase.available ||
                        updateState.phase == AppUpdatePhase.readyToInstall ||
                        updateState.phase == AppUpdatePhase.permissionRequired))
                  FilledButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const UpdateDialog(),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(
                      'Baixar ${updateState.release!.version.display}',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RelayStatusTile extends StatelessWidget {
  final String url;
  final RelayMetrics? metrics;

  const _RelayStatusTile({required this.url, this.metrics});

  @override
  Widget build(BuildContext context) {
    final status = metrics?.status ?? RelayStatus.disconnected;
    final (IconData icon, Color color) = switch (status) {
      RelayStatus.connected => (Icons.check_circle, Colors.green),
      RelayStatus.connecting => (Icons.sync, Colors.amber),
      RelayStatus.error => (Icons.error_outline, Colors.redAccent),
      RelayStatus.disconnected => (Icons.cloud_off, Colors.grey),
    };

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, size: 18, color: color),
      title: Text(url, overflow: TextOverflow.ellipsis),
      trailing: Text(
        status.name,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _LegalAndModerationCard extends ConsumerStatefulWidget {
  const _LegalAndModerationCard();

  @override
  ConsumerState<_LegalAndModerationCard> createState() =>
      _LegalAndModerationCardState();
}

class _LegalAndModerationCardState
    extends ConsumerState<_LegalAndModerationCard> {
  final _wordController = TextEditingController();

  @override
  void dispose() {
    _wordController.dispose();
    super.dispose();
  }

  Future<void> _syncMuteListToRelays(Set<String> words) async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated || session.signer == null) {
      return;
    }
    try {
      await ref.read(libraryRepositoryProvider).saveMuteList(
        muteList: MuteListEntity(
          ownerPubKey: session.pubKeyHex!,
          mutedPubKeys: ref.read(mutedPubKeysProvider),
          mutedWords: words,
          updatedAt: DateTime.now().toUtc(),
        ),
        signer: session.signer!,
      );
    } catch (e) {
      ref.read(appLoggerProvider).warning(
        'SettingsScreen',
        'Falha ao sincronizar palavras silenciadas (NIP-51)',
        error: e,
      );
    }
  }

  Future<void> _addWord() async {
    final word = _wordController.text.trim().toLowerCase();
    if (word.isEmpty) return;
    _wordController.clear();
    await ref.read(appPreferencesProvider.notifier).addMutedWord(word);
    await _syncMuteListToRelays(ref.read(appPreferencesProvider).mutedWords);
  }

  Future<void> _removeWord(String word) async {
    await ref.read(appPreferencesProvider.notifier).removeMutedWord(word);
    await _syncMuteListToRelays(ref.read(appPreferencesProvider).mutedWords);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final prefs = ref.watch(appPreferencesProvider);
    final words = prefs.mutedWords.toList()..sort();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.gavel_outlined, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Políticas, Privacidade & Moderação',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Chip(
                  label: Text(
                    prefs.hasAcceptedCurrentLegal
                        ? 'Aceito v${LegalPolicies.currentVersion}'
                        : 'Pendente',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.description_outlined),
              title: const Text('Termos de Uso, Privacidade (LGPD) & DMCA'),
              subtitle: const Text(
                'Diretrizes da comunidade, regras de vídeo e contato legal',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LegalDocumentsScreen(),
                  ),
                );
              },
            ),
            const Divider(height: 20),
            Text(
              'Palavras silenciadas no Feed (NIP-51)',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _wordController,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _addWord(),
                    decoration: const InputDecoration(
                      hintText: 'Ex.: spoiler, aposta, termo indesejado...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _addWord,
                  child: const Text('Silenciar'),
                ),
              ],
            ),
            if (words.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final w in words)
                    InputChip(
                      label: Text(w),
                      onDeleted: () => _removeWord(w),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

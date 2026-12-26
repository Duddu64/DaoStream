import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/observability/app_logger.dart';
import '../../core/observability/relay_telemetry.dart';
import '../../core/providers/network.dart';
import '../../data/datasources/app_preferences_store.dart';
import '../../data/services/chapter_page_resolver.dart';
import '../../domain/entities/legal_policy.dart';
import '../../domain/entities/relay_status.dart';
import '../../l10n/l10n.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/offline_download_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/update_controller.dart';

/// Tela de Diagnóstico Técnico do DaoStream (M1 — Observabilidade):
/// exibe versão, ambiente, saúde/erros de relays NOSTR, servidores Blossom,
/// tamanho do banco SQLite FTS5, armazenamento offline e logs recentes do [AppLogger],
/// com exportação em 1 toque para a área de transferência.
class DiagnosticsScreen extends ConsumerStatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  ConsumerState<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends ConsumerState<DiagnosticsScreen> {
  int _dbSizeBytes = 0;
  LogLevel? _minLevelFilter;

  @override
  void initState() {
    super.initState();
    _refreshMetrics();
  }

  Future<void> _refreshMetrics() async {
    final bytes = await ref
        .read(persistentLocalEventStoreProvider)
        .persistedSizeBytes();
    if (mounted) {
      setState(() => _dbSizeBytes = bytes);
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  List<LogEntry> _filteredEntries(List<LogEntry> all) {
    final reversed = all.reversed;
    if (_minLevelFilter == null) return reversed.toList(growable: false);
    return reversed
        .where((e) => e.level.index >= _minLevelFilter!.index)
        .toList(growable: false);
  }

  String _buildDiagnosticReport({
    required AppConfig config,
    required String versionDisplay,
    required RelayTelemetrySnapshot telemetry,
    required String storageEngine,
    required int downloadedChapters,
    required int offlineBytes,
    required ChapterSourceRegistry sourceRegistry,
    required MonetizationState monetization,
    required CatalogKeyRing keyRing,
    required AppPreferencesData prefs,
    required bool sdkAdsActive,
    required List<LogEntry> entries,
  }) {
    final buf = StringBuffer()
      ..writeln('# DaoStream Diagnostic Report')
      ..writeln('Generated: ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln('Version: $versionDisplay')
      ..writeln('Environment: ${config.environment.name}')
      ..writeln('Update Repo: ${config.updateGithubRepo}')
      ..writeln('Storage Engine: $storageEngine (${_formatBytes(_dbSizeBytes)})')
      ..writeln(
        'Offline Downloads: $downloadedChapters chapter(s) (${_formatBytes(offlineBytes)})',
      )
      ..writeln(
        'Legal Consent: ${prefs.acceptedLegalVersion ?? 'pending'} '
        '(current=${LegalPolicies.currentVersion}, 18+=${prefs.ageVerified18Plus}, '
        'mutedWords=${prefs.mutedWords.length}, videoAutoplay=${prefs.videoAutoplayMode})',
      )
      ..writeln('')
      ..writeln('## Gateway & Catalog Crypto')
      ..writeln('Gateway URL: ${config.gatewayApiUrl ?? 'disabled'}')
      ..writeln(
        'Plan: ${monetization.entitlement.tier.name} '
        '(ads=${monetization.shouldShowAds}, auth=${monetization.authenticatedSession})',
      )
      ..writeln(
        'SDK Ads: startioConfigured=${config.startioAppId != null}, '
        'unityConfigured=${config.unityGameIdAndroid != null}, '
        'provider=${monetization.sdkAds.provider.name}, '
        'active=$sdkAdsActive, '
        'rewardedPass=${monetization.hasActiveRewardedPass}',
      )
      ..writeln(
        'Catalog Keys: ${keyRing.keyIds.length} loaded '
        '(active=${monetization.activeCatalogKeyId ?? keyRing.activeKeyId ?? 'none'}, '
        'ids=[${keyRing.keyIds.join(', ')}])',
      )
      ..writeln('')
      ..writeln('## Relays (${telemetry.connectedRelayCount}/${config.bootstrapRelays.length} connected)')
      ..writeln(
        'Subscriptions: ${telemetry.activeSubscriptions} | '
        'Accepted: ${telemetry.totalEventsAccepted} | '
        'Duplicate: ${telemetry.totalEventsDuplicate} | '
        'SchnorrCacheHits: ${telemetry.schnorrCacheHits} | '
        'Rejected: ${telemetry.totalEventsRejected}',
      );

    final allRelayUrls = <String>{
      ...config.bootstrapRelays,
      ...telemetry.relays.keys,
    };
    for (final url in allRelayUrls) {
      final m = telemetry.relays[url];
      final status = m?.status.name ?? 'disconnected';
      final errSuffix = (m != null && m.errorCount > 0)
          ? ' | errors=${m.errorCount} (${m.lastErrorMessage ?? 'unknown'})'
          : '';
      buf.writeln('- $url [$status]$errSuffix');
    }

    buf
      ..writeln('')
      ..writeln('## Blossom Servers')
      ..writeln(config.blossomServers.map((s) => '- $s').join('\n'))
      ..writeln('')
      ..writeln(
        '## Reading Sources (thirdPartyAllowed=${sourceRegistry.allowThirdPartySources})',
      );

    for (final src in sourceRegistry.allSources) {
      final status =
          !sourceRegistry.allowThirdPartySources && src.metadata.isThirdParty
          ? 'build-disabled'
          : sourceRegistry.isSourceActive(src.metadata.id)
          ? 'active'
          : 'disabled';
      buf.writeln(
        '- ${src.metadata.id} (${src.metadata.displayName}) [$status]',
      );
    }

    buf
      ..writeln('')
      ..writeln('## Recent Logs (${entries.length})');

    for (final entry in entries.take(60)) {
      final ts = entry.timestamp.toIso8601String();
      final errPart = entry.error != null ? ' | error=${entry.error}' : '';
      buf.writeln(
        '[$ts] [${entry.level.name.toUpperCase()}] [${entry.tag}] ${entry.message}$errPart',
      );
    }

    return buf.toString().trimRight();
  }

  Future<void> _copyReport({
    required AppConfig config,
    required String versionDisplay,
    required RelayTelemetrySnapshot telemetry,
    required String storageEngine,
    required int downloadedChapters,
    required int offlineBytes,
    required ChapterSourceRegistry sourceRegistry,
    required MonetizationState monetization,
    required CatalogKeyRing keyRing,
    required AppPreferencesData prefs,
    required bool sdkAdsActive,
    required List<LogEntry> entries,
  }) async {
    final report = _buildDiagnosticReport(
      config: config,
      versionDisplay: versionDisplay,
      telemetry: telemetry,
      storageEngine: storageEngine,
      downloadedChapters: downloadedChapters,
      offlineBytes: offlineBytes,
      sourceRegistry: sourceRegistry,
      monetization: monetization,
      keyRing: keyRing,
      prefs: prefs,
      sdkAdsActive: sdkAdsActive,
      entries: entries,
    );
    await Clipboard.setData(ClipboardData(text: report));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.l10n.diagnosticsReportCopied),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final config = ref.watch(appConfigProvider);
    final updateState = ref.watch(appUpdateControllerProvider);
    final telemetry =
        ref.watch(relayTelemetryStreamProvider).value ??
        const RelayTelemetrySnapshot();
    final store = ref.watch(persistentLocalEventStoreProvider);
    final downloads = ref.watch(offlineDownloadControllerProvider);
    final sourceRegistry = ref.watch(chapterSourceRegistryProvider);
    final monetization = ref.watch(monetizationControllerProvider);
    final prefs = ref.watch(appPreferencesProvider);
    final sdkAdsActive = ref
        .read(monetizationControllerProvider.notifier)
        .canUseSdkAds(hasLegalConsent: prefs.hasAcceptedCurrentLegal);
    final keyRing = ref.watch(catalogKeyRingProvider);
    final logger = ref.watch(appLoggerProvider);
    final allEntries = logger.recentEntries;
    final filtered = _filteredEntries(allEntries);

    final allRelayUrls = <String>{
      ...config.bootstrapRelays,
      ...telemetry.relays.keys,
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.diagnosticsTitle),
        actions: [
          IconButton(
            tooltip: 'Atualizar métricas',
            icon: const Icon(Icons.refresh),
            onPressed: _refreshMetrics,
          ),
          IconButton(
            tooltip: l10n.diagnosticsCopyReport,
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: () => _copyReport(
              config: config,
              versionDisplay: updateState.installedVersion.display,
              telemetry: telemetry,
              storageEngine: store.storageEngineLabel,
              downloadedChapters: downloads.totalDownloadedChapters,
              offlineBytes: downloads.totalDownloadedBytes,
              sourceRegistry: sourceRegistry,
              monetization: monetization,
              keyRing: keyRing,
              prefs: prefs,
              sdkAdsActive: sdkAdsActive,
              entries: allEntries.reversed.toList(growable: false),
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.monitor_heart_outlined, color: cs.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.diagnosticsSystemSummary,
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
                      const SizedBox(height: 10),
                      _InfoRow(
                        label: l10n.diagnosticsEnvironment,
                        value: config.environment.name.toUpperCase(),
                      ),
                      _InfoRow(
                        label: l10n.diagnosticsStorageEngine,
                        value:
                            '${store.storageEngineLabel} (${_formatBytes(_dbSizeBytes)})',
                      ),
                      _InfoRow(
                        label: l10n.diagnosticsOfflineDownloads,
                        value:
                            '${downloads.totalDownloadedChapters} capítulo(s) • ${_formatBytes(downloads.totalDownloadedBytes)}',
                      ),
                      _InfoRow(
                        label: 'ImageCache',
                        value:
                            '${config.maxImageCacheBytes ~/ (1024 * 1024)} MB • máx. ${config.maxDecodedImageWidthPx}px',
                      ),
                      _InfoRow(
                        label: 'Políticas & LGPD',
                        value: prefs.hasAcceptedCurrentLegal
                            ? 'Aceito (v${prefs.acceptedLegalVersion}) • Autoplay: ${prefs.videoAutoplayMode}'
                            : 'Pendente (v${LegalPolicies.currentVersion}) • Autoplay: ${prefs.videoAutoplayMode}',
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.tonalIcon(
                          onPressed: () => _copyReport(
                            config: config,
                            versionDisplay:
                                updateState.installedVersion.display,
                            telemetry: telemetry,
                            storageEngine: store.storageEngineLabel,
                            downloadedChapters:
                                downloads.totalDownloadedChapters,
                            offlineBytes: downloads.totalDownloadedBytes,
                            sourceRegistry: sourceRegistry,
                            monetization: monetization,
                            keyRing: keyRing,
                            prefs: prefs,
                            sdkAdsActive: sdkAdsActive,
                            entries: allEntries.reversed.toList(
                              growable: false,
                            ),
                          ),
                          icon: const Icon(Icons.copy_all_outlined, size: 18),
                          label: Text(l10n.diagnosticsCopyReport),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.vpn_key_outlined, color: cs.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Gateway & Catálogo Cifrado',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Chip(
                            label: Text(
                              monetization.entitlement.tier.displayName,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _InfoRow(
                        label: 'Endpoint',
                        value: config.gatewayApiUrl ?? 'Desativado',
                      ),
                      _InfoRow(
                        label: 'Sessão NIP-98',
                        value: monetization.authenticatedSession
                            ? 'Autenticada'
                            : 'Anônima',
                      ),
                      _InfoRow(
                        label: 'Anúncios',
                        value: monetization.shouldShowAds
                            ? 'Ativos (Free)'
                            : 'Desativados',
                      ),
                      _InfoRow(
                        label: 'SDK Start.io',
                        value: sdkAdsActive
                            ? 'Elegível e ativo'
                            : (config.startioAppId == null
                                  ? 'Sem App ID neste build'
                                  : 'Inativo (plano/consent/remoto)'),
                      ),
                      _InfoRow(
                        label: 'Chave AES-256 ativa',
                        value:
                            monetization.activeCatalogKeyId ??
                            keyRing.activeKeyId ??
                            'Nenhuma',
                      ),
                      _InfoRow(
                        label: 'Chaves carregadas',
                        value: keyRing.keyIds.isEmpty
                            ? '0'
                            : '${keyRing.keyIds.length} (${keyRing.keyIds.join(', ')})',
                      ),
                      if (monetization.errorMessage != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          monetization.errorMessage!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: monetization.isSyncing
                              ? null
                              : () => ref
                                    .read(
                                      monetizationControllerProvider.notifier,
                                    )
                                    .syncSession(),
                          icon: monetization.isSyncing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.sync, size: 18),
                          label: Text(
                            monetization.isSyncing
                                ? 'Sincronizando Gateway...'
                                : 'Sincronizar Gateway',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Relays NOSTR (${telemetry.connectedRelayCount}/${allRelayUrls.length})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Chip(
                            label: Text(
                              'Subs: ${telemetry.activeSubscriptions}',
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
                              'Duplicados: ${telemetry.totalEventsDuplicate}',
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          Chip(
                            label: Text(
                              'Cache Schnorr: ${telemetry.schnorrCacheHits}',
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
                      for (final url in allRelayUrls)
                        _RelayDiagnosticRow(
                          url: url,
                          metrics: telemetry.relays[url],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${l10n.diagnosticsBlossomServers} (${config.blossomServers.length})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final server in config.blossomServers)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Icon(
                                Icons.cloud_outlined,
                                size: 16,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  server,
                                  style: theme.textTheme.bodySmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${l10n.diagnosticsReadingSources} (${sourceRegistry.activeSources.length}/${sourceRegistry.allSources.length})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final src in sourceRegistry.allSources)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Icon(
                                sourceRegistry.isSourceActive(src.metadata.id)
                                    ? Icons.check_circle_outline
                                    : Icons.pause_circle_outline,
                                size: 16,
                                color: sourceRegistry.isSourceActive(
                                  src.metadata.id,
                                )
                                    ? Colors.green
                                    : cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${src.metadata.displayName} (${src.metadata.id})',
                                  style: theme.textTheme.bodySmall,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                !sourceRegistry.allowThirdPartySources &&
                                        src.metadata.isThirdParty
                                    ? 'build-off'
                                    : sourceRegistry.isSourceActive(
                                        src.metadata.id,
                                      )
                                    ? 'active'
                                    : 'disabled',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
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
                              '${l10n.diagnosticsRecentLogs} (${filtered.length})',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (allEntries.isNotEmpty)
                            TextButton.icon(
                              onPressed: () {
                                logger.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.delete_outline, size: 16),
                              label: Text(l10n.diagnosticsClearLogs),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          ChoiceChip(
                            label: Text(l10n.diagnosticsFilterAll),
                            selected: _minLevelFilter == null,
                            onSelected: (_) =>
                                setState(() => _minLevelFilter = null),
                          ),
                          ChoiceChip(
                            label: Text(l10n.diagnosticsFilterWarnings),
                            selected: _minLevelFilter == LogLevel.warning,
                            onSelected: (_) => setState(
                              () => _minLevelFilter = LogLevel.warning,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(l10n.diagnosticsFilterErrors),
                            selected: _minLevelFilter == LogLevel.error,
                            onSelected: (_) => setState(
                              () => _minLevelFilter = LogLevel.error,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (filtered.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: Text(
                              l10n.diagnosticsNoLogs,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      else
                        for (final entry in filtered.take(50))
                          _LogEntryTile(entry: entry),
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

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RelayDiagnosticRow extends StatelessWidget {
  final String url;
  final RelayMetrics? metrics;

  const _RelayDiagnosticRow({required this.url, this.metrics});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
      subtitle: (metrics != null && metrics!.errorCount > 0)
          ? Text(
              'Erros: ${metrics!.errorCount} • ${metrics!.lastErrorMessage ?? ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            )
          : null,
      trailing: Text(status.name, style: theme.textTheme.bodySmall),
    );
  }
}

class _LogEntryTile extends StatelessWidget {
  final LogEntry entry;

  const _LogEntryTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final color = switch (entry.level) {
      LogLevel.debug => cs.onSurfaceVariant,
      LogLevel.info => cs.primary,
      LogLevel.warning => Colors.amber.shade700,
      LogLevel.error => cs.error,
    };

    final timeStr =
        '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
        '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
        '${entry.timestamp.second.toString().padLeft(2, '0')}';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                entry.level.name.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.tag,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                timeStr,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(entry.message, style: theme.textTheme.bodySmall),
          if (entry.error != null) ...[
            const SizedBox(height: 2),
            Text(
              '${entry.error}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          ],
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/offline_chapter_storage.dart';
import '../../l10n/l10n.dart';
import '../controllers/chapter_updates_controller.dart';
import '../controllers/offline_download_controller.dart';
import '../controllers/preferences_controller.dart';
import '../utils/chapter_grouping.dart';
import 'reader_screen.dart';

String _formatDiskSize(int bytes) {
  if (bytes <= 0) return '0 KB';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

/// Gerenciador de Downloads Offline do DaoStream:
/// exibe a fila ativa com progresso por página, capítulos salvos agrupados por
/// obra com leitura instantânea 100% offline e limpeza de armazenamento.
class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(offlineDownloadControllerProvider);
    final storageSupported = ref.watch(offlineChapterStorageProvider).isSupported;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final activeJobs = downloads.jobsByKey.values.toList(growable: false);
    final groupedByWork = <String, List<DownloadedChapterRecord>>{};
    for (final rec in downloads.downloadedByKey.values) {
      groupedByWork
          .putIfAbsent(rec.workKey, () => <DownloadedChapterRecord>[])
          .add(rec);
    }
    for (final list in groupedByWork.values) {
      list.sort((a, b) => a.chapterNumber.compareTo(b.chapterNumber));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.downloadsTitle),
        actions: [
          if (downloads.totalDownloadedChapters > 0)
            IconButton(
              tooltip: 'Limpar todos os downloads',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Limpar todos os downloads?'),
                    content: Text(
                      'Isso removerá ${downloads.totalDownloadedChapters} capítulo(s) (${_formatDiskSize(downloads.totalDownloadedBytes)}) do dispositivo.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: const Text('Cancelar'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: const Text('Limpar tudo'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await ref
                      .read(offlineDownloadControllerProvider.notifier)
                      .clearAllDownloads();
                }
              },
            ),
        ],
      ),
      body: !storageSupported
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Downloads offline de capítulos estão disponíveis no app Android e Desktop.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: cs.primaryContainer,
                      child: Icon(Icons.offline_pin_rounded, color: cs.primary),
                    ),
                    title: Text(
                      '${downloads.totalDownloadedChapters} capítulo(s) salvo(s)',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      'Espaço usado: ${_formatDiskSize(downloads.totalDownloadedBytes)}'
                      '${downloads.activeJobsCount > 0 ? ' • ${downloads.activeJobsCount} na fila' : ''}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Verificar novos capítulos agora',
                      icon: const Icon(Icons.sync_rounded),
                      onPressed: () async {
                        final count = await ref
                            .read(chapterUpdatesControllerProvider.notifier)
                            .checkForNewChapters(notify: false);
                        if (!context.mounted) return;
                        final alerts = ref
                            .read(chapterUpdatesControllerProvider)
                            .alerts;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              alerts.isNotEmpty
                                  ? '${alerts.length} obra(s) com capítulos novos verificadas.'
                                  : 'Biblioteca em dia ($count atualização).',
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _DownloadAutomationCard(),
                if (activeJobs.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Fila de downloads',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final job in activeJobs)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${job.work.title} • Cap. ${job.chapter.chapterNumberRaw} (${formatChapterLanguageBadge(job.chapter.language)})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge,
                                  ),
                                ),
                                IconButton(
                                  tooltip: job.status ==
                                          OfflineDownloadStatus.failed
                                      ? 'Tentar novamente'
                                      : 'Cancelar',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    job.status == OfflineDownloadStatus.failed
                                        ? Icons.refresh
                                        : Icons.close,
                                    size: 18,
                                  ),
                                  onPressed: () {
                                    final ctrl = ref.read(
                                      offlineDownloadControllerProvider
                                          .notifier,
                                    );
                                    if (job.status ==
                                        OfflineDownloadStatus.failed) {
                                      ctrl.enqueueChapter(
                                        work: job.work,
                                        chapter: job.chapter,
                                      );
                                    } else {
                                      ctrl.cancelDownload(job.chapterKey);
                                    }
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (job.status == OfflineDownloadStatus.failed)
                              Text(
                                job.errorMessage ?? 'Falha ao baixar capítulo.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.error,
                                ),
                              )
                            else ...[
                              LinearProgressIndicator(value: job.progress),
                              const SizedBox(height: 4),
                              Text(
                                switch (job.status) {
                                  OfflineDownloadStatus.queued => 'Na fila...',
                                  OfflineDownloadStatus.resolving =>
                                    'Buscando páginas...',
                                  OfflineDownloadStatus.downloading =>
                                    'Baixando página ${job.completedPages} de ${job.totalPages}',
                                  OfflineDownloadStatus.failed => 'Erro',
                                },
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 16),
                if (groupedByWork.isEmpty && activeJobs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.download_for_offline_outlined,
                          size: 52,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Nenhum capítulo baixado ainda',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Abra qualquer obra no Explorar e toque no ícone de download ao lado de um capítulo (ou "Baixar tudo") para ler sem internet.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  for (final entry in groupedByWork.entries) ...[
                    _OfflineWorkGroupCard(records: entry.value),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
    );
  }
}

class _OfflineWorkGroupCard extends ConsumerWidget {
  final List<DownloadedChapterRecord> records;

  const _OfflineWorkGroupCard({required this.records});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final first = records.first;
    final work = first.toOfflineWorkEntity();
    final allChapters = records
        .map((r) => r.toOfflineChapterEntity())
        .toList(growable: false);
    final totalBytes = records.fold<int>(0, (s, r) => s + r.totalBytes);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: true,
        leading: const Icon(Icons.auto_stories_outlined),
        title: Text(
          first.workTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${records.length} capítulo(s) • ${_formatDiskSize(totalBytes)}',
        ),
        children: [
          for (var i = 0; i < records.length; i++)
            ListTile(
              dense: true,
              leading: Icon(
                Icons.offline_pin_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(
                'Cap. ${records[i].chapterNumberRaw} — ${records[i].chapterTitle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${formatChapterLanguageBadge(records[i].language)} • ${records[i].pageCount} págs • ${_formatDiskSize(records[i].totalBytes)}',
              ),
              trailing: IconButton(
                tooltip: 'Remover download',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => ref
                    .read(offlineDownloadControllerProvider.notifier)
                    .deleteDownloadedChapter(records[i].chapterKey),
              ),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReaderScreen(
                      work: work,
                      chapter: allChapters[i],
                      allChapters: allChapters,
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _DownloadAutomationCard extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider);
    final ctrl = ref.read(appPreferencesProvider.notifier);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Card(
      child: ExpansionTile(
        leading: Icon(Icons.auto_mode_rounded, color: cs.primary),
        title: Text(
          'Automação de Downloads',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          prefs.autoDownloadNewChapters
              ? (prefs.autoDownloadWifiOnly
                    ? 'Auto-download ativo (somente Wi-Fi)'
                    : 'Auto-download ativo (qualquer rede)')
              : 'Desativado • configure auto-download e limpeza',
          style: theme.textTheme.bodySmall?.copyWith(
            color: cs.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Baixar novos capítulos automaticamente'),
            subtitle: const Text(
              'Enfileira lançamentos das obras em Lendo e Favoritos ao sincronizar',
            ),
            value: prefs.autoDownloadNewChapters,
            onChanged: ctrl.setAutoDownloadNewChapters,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Somente no Wi-Fi'),
            subtitle: const Text(
              'Evita consumir dados móveis durante o auto-download',
            ),
            value: prefs.autoDownloadWifiOnly,
            onChanged: prefs.autoDownloadNewChapters
                ? ctrl.setAutoDownloadWifiOnly
                : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Apagar capítulo baixado após ler'),
            subtitle: const Text(
              'Libera espaço automaticamente ao chegar à última página',
            ),
            value: prefs.autoDeleteReadDownloads,
            onChanged: ctrl.setAutoDeleteReadDownloads,
          ),
        ],
      ),
    );
  }
}

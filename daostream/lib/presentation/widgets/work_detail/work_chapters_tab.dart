import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/entities/chapter.dart';
import '../../../domain/entities/work.dart';
import '../../controllers/offline_download_controller.dart';
import '../../screens/publish_chapter_screen.dart';
import '../../screens/reader_screen.dart';
import '../../utils/chapter_grouping.dart';

class WorkChaptersTab extends ConsumerStatefulWidget {
  final WorkEntity work;
  final AsyncValue<List<ChapterEntity>> chaptersAsync;
  final Set<String> readChapters;
  final String? currentUserPubKey;
  final Future<void> Function(String url) onOpenExternalUrl;

  const WorkChaptersTab({
    super.key,
    required this.work,
    required this.chaptersAsync,
    required this.readChapters,
    this.currentUserPubKey,
    required this.onOpenExternalUrl,
  });

  @override
  ConsumerState<WorkChaptersTab> createState() => _WorkChaptersTabState();
}

class _WorkChaptersTabState extends ConsumerState<WorkChaptersTab> {
  /// `null` = Todos os idiomas (agrupados por capítulo com pílulas clicáveis).
  String? _selectedLangKey;

  void _openChapter(
    BuildContext context,
    ChapterEntity chapter,
    List<ChapterEntity> allChapters,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          work: widget.work,
          chapter: chapter,
          allChapters: allChapters,
        ),
      ),
    );
  }

  Future<void> _downloadAllVisible(
    BuildContext context,
    List<ChapterGroup> groups,
    String? activeLang,
  ) async {
    final targets = groups
        .map((g) => g.preferredTranslation(preferredLangKey: activeLang))
        .toList(growable: false);
    final added = await ref
        .read(offlineDownloadControllerProvider.notifier)
        .enqueueBatch(work: widget.work, chapters: targets);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added > 0
              ? '$added capítulo(s) adicionado(s) à fila de downloads offline.'
              : 'Todos os capítulos visíveis já estão baixados ou na fila.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final downloads = ref.watch(offlineDownloadControllerProvider);
    final storageSupported = ref.watch(offlineChapterStorageProvider).isSupported;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PublishChapterScreen(work: widget.work),
                      ),
                    );
                  },
                  icon: const Icon(Icons.add_box_outlined, size: 18),
                  label: const Text('Publicar capítulo'),
                ),
              ),
              if (storageSupported &&
                  (widget.chaptersAsync.value?.isNotEmpty ?? false)) ...[
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: () {
                    final all = widget.chaptersAsync.value ?? const [];
                    final avail = extractAvailableChapterLanguages(all);
                    final activeLang =
                        _selectedLangKey != null &&
                            avail.contains(_selectedLangKey)
                        ? _selectedLangKey
                        : null;
                    final groups = groupChaptersByNumber(
                      all,
                      filterLangKey: activeLang,
                    );
                    _downloadAllVisible(context, groups, activeLang);
                  },
                  icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                  label: const Text('Baixar tudo'),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: widget.chaptersAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) =>
                Center(child: Text('Erro ao carregar capítulos: $err')),
            data: (chapters) {
              if (chapters.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Nenhum capítulo publicado para esta obra ainda.',
                    ),
                  ),
                );
              }

              final availableLangs = extractAvailableChapterLanguages(chapters);
              final activeLang =
                  _selectedLangKey != null &&
                      availableLangs.contains(_selectedLangKey)
                  ? _selectedLangKey
                  : null;
              final groups = groupChaptersByNumber(
                chapters,
                filterLangKey: activeLang,
              );

              return Column(
                children: [
                  if (availableLangs.length > 1)
                    SizedBox(
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                        children: [
                          ChoiceChip(
                            label: Text(
                              'Todos (${groupChaptersByNumber(chapters).length})',
                            ),
                            selected: activeLang == null,
                            onSelected: (_) =>
                                setState(() => _selectedLangKey = null),
                          ),
                          const SizedBox(width: 6),
                          for (final langKey in availableLangs) ...[
                            ChoiceChip(
                              avatar: const Icon(Icons.translate, size: 15),
                              label: Text(
                                '${formatChapterLanguageBadge(langKey)} '
                                '(${groupChaptersByNumber(chapters, filterLangKey: langKey).length})',
                              ),
                              selected: activeLang == langKey,
                              onSelected: (_) =>
                                  setState(() => _selectedLangKey = langKey),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: groups.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final group = groups[index];
                        final chapter = group.preferredTranslation(
                          preferredLangKey: activeLang,
                        );
                        final isRead = widget.readChapters.contains(
                          group.chapterNumberRaw,
                        );
                        final sourceLabel = switch (chapter.sourceType) {
                          ChapterSourceType.creatorOriginal => 'Original',
                          ChapterSourceType.officialLink => 'Oficial',
                          ChapterSourceType.communityScanlation => 'Scan',
                        };

                        final isPublisher =
                            widget.currentUserPubKey != null &&
                            widget.currentUserPubKey ==
                                chapter.publisherPubKey.toLowerCase();

                        return Card(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () =>
                                _openChapter(context, chapter, chapters),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        isRead
                                            ? Icons.check_circle
                                            : Icons.menu_book_outlined,
                                        color: isRead
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Cap. ${chapter.chapterNumberRaw} — ${chapter.title}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${chapter.language} • $sourceLabel${chapter.groupName != null ? ' • ${chapter.groupName}' : ''}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: cs.onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (storageSupported)
                                        ChapterDownloadAction(
                                          work: widget.work,
                                          chapter: chapter,
                                          isDownloaded: downloads.isDownloaded(
                                            chapter.coordinate.toTagValue(),
                                          ),
                                          job: downloads.jobFor(
                                            chapter.coordinate.toTagValue(),
                                          ),
                                        ),
                                      if (chapter.isExternalOnly &&
                                          chapter.externalUrl != null)
                                        IconButton(
                                          tooltip: 'Abrir link oficial',
                                          icon: const Icon(
                                            Icons.open_in_new,
                                            size: 18,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () =>
                                              widget.onOpenExternalUrl(
                                                chapter.externalUrl!,
                                              ),
                                        ),
                                      if (isPublisher)
                                        IconButton(
                                          tooltip:
                                              'Editar capítulo (kind 35002)',
                                          icon: const Icon(
                                            Icons.edit_outlined,
                                            size: 18,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute<void>(
                                                builder: (_) =>
                                                    PublishChapterScreen(
                                                      work: widget.work,
                                                      existingChapter: chapter,
                                                    ),
                                              ),
                                            );
                                          },
                                        ),
                                      const Icon(Icons.chevron_right),
                                    ],
                                  ),
                                  if (group.isMultilingual) ...[
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final variant
                                            in group.translations)
                                          ActionChip(
                                            visualDensity:
                                                VisualDensity.compact,
                                            avatar: Icon(
                                              Icons.translate,
                                              size: 14,
                                              color:
                                                  variant.coordinate ==
                                                      chapter.coordinate
                                                  ? cs.primary
                                                  : cs.onSurfaceVariant,
                                            ),
                                            label: Text(
                                              formatChapterLanguageBadge(
                                                variant.language,
                                              ),
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                            onPressed: () => _openChapter(
                                              context,
                                              variant,
                                              chapters,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class ChapterDownloadAction extends ConsumerWidget {
  final WorkEntity work;
  final ChapterEntity chapter;
  final bool isDownloaded;
  final OfflineDownloadJob? job;

  const ChapterDownloadAction({
    super.key,
    required this.work,
    required this.chapter,
    required this.isDownloaded,
    this.job,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final key = chapter.coordinate.toTagValue();

    if (isDownloaded) {
      return IconButton(
        tooltip: 'Baixado offline (toque para remover)',
        visualDensity: VisualDensity.compact,
        icon: Icon(Icons.offline_pin_rounded, size: 20, color: cs.primary),
        onPressed: () async {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Remover download offline?'),
              content: Text(
                'Cap. ${chapter.chapterNumberRaw} será removido do armazenamento local.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Remover'),
                ),
              ],
            ),
          );
          if (confirmed == true) {
            await ref
                .read(offlineDownloadControllerProvider.notifier)
                .deleteDownloadedChapter(key);
          }
        },
      );
    }

    if (job != null && job!.isActive) {
      return IconButton(
        tooltip: 'Cancelar download (${job!.completedPages}/${job!.totalPages})',
        visualDensity: VisualDensity.compact,
        onPressed: () => ref
            .read(offlineDownloadControllerProvider.notifier)
            .cancelDownload(key),
        icon: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            value: job!.progress,
            strokeWidth: 2.2,
          ),
        ),
      );
    }

    if (job != null && job!.status == OfflineDownloadStatus.failed) {
      return IconButton(
        tooltip: job!.errorMessage ?? 'Falha ao baixar — tentar novamente',
        visualDensity: VisualDensity.compact,
        icon: Icon(Icons.error_outline, size: 20, color: cs.error),
        onPressed: () => ref
            .read(offlineDownloadControllerProvider.notifier)
            .enqueueChapter(work: work, chapter: chapter),
      );
    }

    return IconButton(
      tooltip: 'Baixar capítulo offline',
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.download_for_offline_outlined, size: 20),
      onPressed: () => ref
          .read(offlineDownloadControllerProvider.notifier)
          .enqueueChapter(work: work, chapter: chapter),
    );
  }
}

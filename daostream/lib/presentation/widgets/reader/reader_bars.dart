import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/services/external_url_launcher.dart';
import '../../../domain/entities/chapter.dart';
import '../../utils/chapter_grouping.dart';
import '../native_ad_card.dart';

class ReaderTopBar extends StatelessWidget {
  final String title;
  final String subtitle;
  final ChapterEntity currentChapter;
  final List<ChapterEntity> translations;
  final bool hasChaptersList;
  final bool isCurrentPageBookmarked;
  final int workBookmarksCount;
  final VoidCallback? onTogglePageBookmark;
  final VoidCallback? onOpenBookmarksList;
  final VoidCallback onOpenChaptersList;
  final ValueChanged<ChapterEntity> onSelectTranslation;
  final VoidCallback onBack;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenComments;

  const ReaderTopBar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.currentChapter,
    required this.translations,
    required this.hasChaptersList,
    this.isCurrentPageBookmarked = false,
    this.workBookmarksCount = 0,
    this.onTogglePageBookmark,
    this.onOpenBookmarksList,
    required this.onOpenChaptersList,
    required this.onSelectTranslation,
    required this.onBack,
    required this.onOpenSettings,
    required this.onOpenComments,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.82),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Voltar',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: onBack,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (translations.length > 1)
                PopupMenuButton<ChapterEntity>(
                  tooltip: 'Trocar idioma do capítulo',
                  onSelected: onSelectTranslation,
                  itemBuilder: (_) => [
                    for (final variant in translations)
                      PopupMenuItem<ChapterEntity>(
                        value: variant,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              variant.coordinate == currentChapter.coordinate
                                  ? Icons.check_circle
                                  : Icons.translate,
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${formatChapterLanguageBadge(variant.language)}'
                              '${variant.groupName != null ? ' • ${variant.groupName}' : ''}',
                            ),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.translate,
                          size: 14,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          formatChapterLanguageBadge(currentChapter.language),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (onTogglePageBookmark != null)
                IconButton(
                  tooltip: isCurrentPageBookmarked
                      ? 'Remover marcador desta página'
                      : 'Favoritar página atual',
                  icon: Badge(
                    isLabelVisible:
                        workBookmarksCount > 0 && !isCurrentPageBookmarked,
                    label: Text('$workBookmarksCount'),
                    child: Icon(
                      isCurrentPageBookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      color: isCurrentPageBookmarked
                          ? Colors.amberAccent
                          : Colors.white,
                    ),
                  ),
                  onPressed: onTogglePageBookmark,
                ),
              if (hasChaptersList)
                IconButton(
                  tooltip: 'Lista de capítulos',
                  icon: const Icon(Icons.list_alt_rounded, color: Colors.white),
                  onPressed: onOpenChaptersList,
                ),
              IconButton(
                tooltip: 'Discussão do capítulo',
                icon: const Icon(Icons.forum_outlined, color: Colors.white),
                onPressed: onOpenComments,
              ),
              IconButton(
                tooltip: 'Configurações do leitor',
                icon: const Icon(Icons.tune, color: Colors.white),
                onPressed: onOpenSettings,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderBottomBar extends StatelessWidget {
  final int currentPage;
  final int totalPages;
  final bool showAutoScroll;
  final bool isAutoScrolling;
  final VoidCallback onToggleAutoScroll;
  final ValueChanged<int> onJumpToPage;
  final VoidCallback? onPreviousChapter;
  final VoidCallback? onNextChapter;

  const ReaderBottomBar({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.showAutoScroll,
    required this.isAutoScrolling,
    required this.onToggleAutoScroll,
    required this.onJumpToPage,
    this.onPreviousChapter,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.82),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Capítulo anterior',
                icon: const Icon(Icons.skip_previous, color: Colors.white),
                onPressed: onPreviousChapter,
              ),
              Text(
                '${currentPage + 1}/$totalPages',
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              Expanded(
                child: Slider(
                  value: currentPage.toDouble().clamp(
                    0,
                    (totalPages - 1).toDouble(),
                  ),
                  min: 0,
                  max: totalPages <= 1 ? 1 : (totalPages - 1).toDouble(),
                  divisions: totalPages <= 1 ? 1 : totalPages - 1,
                  onChanged: (v) => onJumpToPage(v.round()),
                ),
              ),
              if (showAutoScroll)
                IconButton(
                  tooltip: isAutoScrolling
                      ? 'Pausar auto-scroll'
                      : 'Iniciar auto-scroll',
                  icon: Icon(
                    isAutoScrolling
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    color: Colors.white,
                  ),
                  onPressed: onToggleAutoScroll,
                ),
              IconButton(
                tooltip: 'Próximo capítulo',
                icon: const Icon(Icons.skip_next, color: Colors.white),
                onPressed: onNextChapter,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderChapterEndCard extends StatelessWidget {
  final ChapterEntity chapter;
  final ChapterEntity? nextChapter;
  final String? workSlug;
  final String? workTitle;
  final VoidCallback onOpenComments;
  final VoidCallback? onNextChapter;

  const ReaderChapterEndCard({
    super.key,
    required this.chapter,
    required this.nextChapter,
    this.workSlug,
    this.workTitle,
    required this.onOpenComments,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 96),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Fim do Capítulo ${chapter.chapterNumberRaw}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onOpenComments,
                    icon: const Icon(Icons.forum_outlined),
                    label: const Text('Discussão do capítulo'),
                  ),
                  if (onNextChapter != null && nextChapter != null)
                    FilledButton.icon(
                      onPressed: onNextChapter,
                      icon: const Icon(Icons.arrow_forward),
                      label: Text('Cap. ${nextChapter!.chapterNumberRaw}'),
                    ),
                ],
              ),
              ReaderEndAdBanner(
                workSlug: workSlug,
                workTitle: workTitle,
                rotationSeed: chapter.chapterNumber.round(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderExternalChapterView extends ConsumerWidget {
  final ChapterEntity chapter;
  final String? errorMessage;
  final List<ChapterEntity> translations;
  final ValueChanged<ChapterEntity> onSelectTranslation;
  final VoidCallback? onRetryResolve;
  final VoidCallback onOpenComments;

  const ReaderExternalChapterView({
    super.key,
    required this.chapter,
    this.errorMessage,
    this.translations = const [],
    required this.onSelectTranslation,
    this.onRetryResolve,
    required this.onOpenComments,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = chapter.externalUrl;
    final otherTranslations = translations
        .where((t) => t.coordinate != chapter.coordinate)
        .toList(growable: false);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.open_in_new, size: 40),
                  const SizedBox(height: 12),
                  Text(
                    'Capítulo disponível em fonte oficial',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Este capítulo não possui páginas hospedadas diretamente no NOSTR/MangaDex — a editora disponibiliza a leitura no link oficial abaixo.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorMessage!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SelectableText(
                    url ?? '',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (url != null && url.isNotEmpty) ...[
                        FilledButton.icon(
                          onPressed: () async {
                            final ok = await ref.read(
                              safeInAppUrlLauncherProvider,
                            )(url);
                            if (!ok && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Não foi possível abrir o leitor integrado.',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.chrome_reader_mode_outlined),
                          label: const Text('Ler no navegador integrado'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final ok = await ref.read(safeUrlLauncherProvider)(
                              url,
                            );
                            if (!ok && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Não foi possível abrir a URL oficial.',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Abrir no site oficial'),
                        ),
                      ],
                      if (onRetryResolve != null)
                        OutlinedButton.icon(
                          onPressed: onRetryResolve,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Buscar páginas'),
                        ),
                      OutlinedButton.icon(
                        onPressed: onOpenComments,
                        icon: const Icon(Icons.forum_outlined),
                        label: const Text('Abrir discussão do capítulo'),
                      ),
                    ],
                  ),
                  if (otherTranslations.isNotEmpty) ...[
                    const Divider(height: 24),
                    Text(
                      'Tentar outro idioma deste capítulo:',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final alt in otherTranslations)
                          ActionChip(
                            avatar: const Icon(Icons.translate, size: 15),
                            label: Text(
                              formatChapterLanguageBadge(alt.language),
                            ),
                            onPressed: () => onSelectTranslation(alt),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

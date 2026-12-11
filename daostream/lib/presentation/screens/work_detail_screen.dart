import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/services/external_url_launcher.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/offline_download_controller.dart';
import '../controllers/work_detail_controller.dart';
import '../utils/chapter_grouping.dart';
import '../widgets/post_composer_sheet.dart';
import '../widgets/spoiler_shield.dart';
import 'publish_chapter_screen.dart';
import 'publish_work_screen.dart';
import 'reader_screen.dart';
import 'user_profile_screen.dart';

class WorkDetailScreen extends ConsumerStatefulWidget {
  final WorkEntity work;

  const WorkDetailScreen({super.key, required this.work});

  @override
  ConsumerState<WorkDetailScreen> createState() => _WorkDetailScreenState();
}

class _WorkDetailScreenState extends ConsumerState<WorkDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late WorkEntity _work;

  @override
  void initState() {
    super.initState();
    _work = widget.work;
    _tabController = TabController(length: 3, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(libraryControllerProvider.notifier).hydrateWorkMetadata(_work);
      }
    });
  }

  Future<void> _editWork() async {
    final updated = await Navigator.of(context).push<WorkEntity>(
      MaterialPageRoute<WorkEntity>(
        builder: (_) => PublishWorkScreen(existingWork: _work),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _work = updated);
    }
  }

  Future<void> _openExternalUrl(String url) async {
    final launched = await ref.read(safeUrlLauncherProvider)(url);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível abrir o link oficial.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _selectReadingStatus() async {
    final currentCategory = ref
        .read(libraryControllerProvider)
        .categoryOf(widget.work.coordinate);

    final selected = await showModalBottomSheet<ReadingListCategory>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final cat in const [
              ReadingListCategory.reading,
              ReadingListCategory.planToRead,
              ReadingListCategory.completed,
              ReadingListCategory.onHold,
              ReadingListCategory.dropped,
            ])
              ListTile(
                leading: Icon(
                  currentCategory == cat
                      ? Icons.check_circle
                      : Icons.bookmark_border,
                ),
                title: Text(cat.defaultTitle),
                onTap: () => Navigator.of(ctx).pop(cat),
              ),
          ],
        ),
      ),
    );

    if (selected == null) return;
    await ref
        .read(libraryControllerProvider.notifier)
        .setWorkStatusCategory(widget.work, selected);
  }

  void _openReviewComposer() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ReviewComposerSheet(work: widget.work),
    );
  }

  @override
  Widget build(BuildContext context) {
    final work = _work;
    final theme = Theme.of(context);
    final authSession = ref.watch(authControllerProvider).value;
    final isWorkCreator =
        authSession?.pubKeyHex?.toLowerCase() ==
        work.creatorPubKey.toLowerCase();
    final library = ref.watch(libraryControllerProvider);
    final statusCategory = library.categoryOf(work.coordinate);
    final isFav = library.isFavorite(work.coordinate);
    final progress = library.progressFor(work.coordinate);

    final chaptersAsync = ref.watch(workChaptersProvider(work.coordinate));
    final reviewsAsync = ref.watch(workReviewsProvider(work.coordinate));
    final commentsAsync = ref.watch(addressCommentsProvider(work.coordinate));

    final chapters = chaptersAsync.value ?? const <ChapterEntity>[];
    ChapterEntity? resumeChapter;
    var resumePage = 0;
    var resumeScrollRatio = 0.0;
    if (chapters.isNotEmpty) {
      if (progress != null) {
        for (final ch in chapters) {
          if (ch.coordinate == progress.lastChapterCoordinate ||
              ch.chapterNumberRaw == progress.lastChapterNumber) {
            resumeChapter = ch;
            resumePage = progress.currentPage;
            resumeScrollRatio = progress.scrollRatio;
            break;
          }
        }
      }
      if (resumeChapter == null) {
        final grouped = groupChaptersByNumber(chapters);
        resumeChapter = grouped.isNotEmpty
            ? grouped.first.preferredTranslation()
            : chapters.first;
      }
    }

    final reviews = reviewsAsync.value ?? const <ReviewEntity>[];
    final avgScore = reviews.isEmpty
        ? null
        : reviews.fold<double>(0, (s, r) => s + r.normalizedScore10) /
              reviews.length;

    return Scaffold(
      body: NestedScrollView(
        headerSliverBuilder: (context, innerBoxIsScrolled) => [
          SliverAppBar(
            pinned: true,
            title: Text(work.title),
            actions: [
              if (isWorkCreator)
                IconButton(
                  tooltip: 'Editar obra (kind 35001)',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: _editWork,
                ),
              IconButton(
                tooltip: 'Perfil do criador',
                icon: const Icon(Icons.person_outline),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          UserProfileScreen(pubKeyHex: work.creatorPubKey),
                    ),
                  );
                },
              ),
              IconButton(
                tooltip: 'Comentar no feed sobre esta obra',
                icon: const Icon(Icons.share_outlined),
                onPressed: () {
                  showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => PostComposerSheet(initialWork: work),
                  );
                },
              ),
              IconButton(
                tooltip: isFav ? 'Remover dos favoritos' : 'Favoritar',
                icon: Icon(isFav ? Icons.favorite : Icons.favorite_border),
                onPressed: () => ref
                    .read(libraryControllerProvider.notifier)
                    .setWorkStatusCategory(work, ReadingListCategory.favorites),
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Stack(
              children: [
                if (work.coverUrl.isNotEmpty)
                  Positioned.fill(
                    child: ClipRect(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                        child: Opacity(
                          opacity: theme.brightness == Brightness.dark
                              ? 0.22
                              : 0.14,
                          child: Image.network(
                            work.coverUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          theme.colorScheme.surface.withValues(alpha: 0.35),
                          theme.colorScheme.surface,
                        ],
                      ),
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Hero(
                            tag: 'work-cover-${work.canonicalKey}',
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: SizedBox(
                                width: 96,
                                height: 138,
                                child: work.coverUrl.isNotEmpty
                                    ? Image.network(
                                        work.coverUrl,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => Container(
                                          color: theme
                                              .colorScheme
                                              .surfaceContainerHighest,
                                          child: const Icon(
                                            Icons.auto_stories_outlined,
                                          ),
                                        ),
                                      )
                                    : Container(
                                        color: theme
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: const Icon(
                                          Icons.auto_stories_outlined,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  work.title,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (work.altTitles.isNotEmpty)
                                  Text(
                                    work.altTitles.first.title,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    if (DaoStreamCurators.isOfficialCurator(
                                      work.creatorPubKey,
                                    ))
                                      Chip(
                                        avatar: Icon(
                                          Icons.verified_rounded,
                                          size: 16,
                                          color: theme.colorScheme.primary,
                                        ),
                                        label: const Text('Curadoria Oficial'),
                                        backgroundColor: theme
                                            .colorScheme
                                            .primaryContainer
                                            .withValues(alpha: 0.72),
                                        side: BorderSide(
                                          color: theme.colorScheme.primary
                                              .withValues(alpha: 0.45),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    Chip(
                                      label: Text(
                                        work.workType.name.toUpperCase(),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    Chip(
                                      label: Text(work.status.name),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    if (avgScore != null)
                                      Chip(
                                        avatar: const Icon(
                                          Icons.star_rounded,
                                          size: 15,
                                          color: Colors.amber,
                                        ),
                                        label: Text(
                                          '${avgScore.toStringAsFixed(1)} (${reviews.length})',
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (resumeChapter != null)
                                      FilledButton.icon(
                                        onPressed: () {
                                          Navigator.of(context).push(
                                            MaterialPageRoute<void>(
                                              builder: (_) => ReaderScreen(
                                                work: work,
                                                chapter: resumeChapter!,
                                                allChapters: chapters,
                                                initialPage: resumePage,
                                                initialScrollRatio:
                                                    resumeScrollRatio,
                                              ),
                                            ),
                                          );
                                        },
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                        ),
                                        label: Text(
                                          progress?.lastChapterNumber != null
                                              ? 'Continuar Cap. ${resumeChapter.chapterNumberRaw}${resumePage > 0 ? ' (Pág. ${resumePage + 1})' : ''}'
                                              : 'Começar Cap. ${resumeChapter.chapterNumberRaw}',
                                        ),
                                      ),
                                    FilledButton.tonalIcon(
                                      onPressed: _selectReadingStatus,
                                      icon: const Icon(
                                        Icons.bookmark_add_outlined,
                                      ),
                                      label: Text(
                                        statusCategory?.defaultTitle ??
                                            'Na biblioteca',
                                      ),
                                    ),
                                    if (work.officialLinks.isNotEmpty)
                                      OutlinedButton.icon(
                                        onPressed: () => _openExternalUrl(
                                          work.officialLinks.first,
                                        ),
                                        icon: const Icon(
                                          Icons.open_in_new,
                                          size: 16,
                                        ),
                                        label: const Text('Site oficial'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (work.summary.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          work.summary,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (work.genres.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: SizedBox(
                          height: 32,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: work.genres.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 6),
                            itemBuilder: (_, idx) => Chip(
                              label: Text(work.genres[idx].name),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _WorkTabBarDelegate(
              TabBar(
                controller: _tabController,
                tabs: const [
                  Tab(text: 'Capítulos'),
                  Tab(text: 'Reviews'),
                  Tab(text: 'Discussão'),
                ],
              ),
              theme.colorScheme.surface,
            ),
          ),
        ],
        body: TabBarView(
          controller: _tabController,
          children: [
            _ChaptersTab(
              work: work,
              chaptersAsync: chaptersAsync,
              readChapters: progress?.readChapters ?? const {},
              currentUserPubKey: authSession?.pubKeyHex?.toLowerCase(),
              onOpenExternalUrl: _openExternalUrl,
            ),
            _ReviewsTab(
              reviewsAsync: reviewsAsync,
              onWriteReview: _openReviewComposer,
            ),
            _WorkDiscussionTab(
              workCoordinate: work.coordinate,
              commentsAsync: commentsAsync,
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkTabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color backgroundColor;

  _WorkTabBarDelegate(this.tabBar, this.backgroundColor);

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(color: backgroundColor, child: tabBar);
  }

  @override
  bool shouldRebuild(covariant _WorkTabBarDelegate oldDelegate) =>
      tabBar != oldDelegate.tabBar ||
      backgroundColor != oldDelegate.backgroundColor;
}

class _ChaptersTab extends ConsumerStatefulWidget {
  final WorkEntity work;
  final AsyncValue<List<ChapterEntity>> chaptersAsync;
  final Set<String> readChapters;
  final String? currentUserPubKey;
  final Future<void> Function(String url) onOpenExternalUrl;

  const _ChaptersTab({
    required this.work,
    required this.chaptersAsync,
    required this.readChapters,
    this.currentUserPubKey,
    required this.onOpenExternalUrl,
  });

  @override
  ConsumerState<_ChaptersTab> createState() => _ChaptersTabState();
}

class _ChaptersTabState extends ConsumerState<_ChaptersTab> {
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
                            label: Text('Todos (${groupChaptersByNumber(chapters).length})'),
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
                                        _ChapterDownloadAction(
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

class _ChapterDownloadAction extends ConsumerWidget {
  final WorkEntity work;
  final ChapterEntity chapter;
  final bool isDownloaded;
  final OfflineDownloadJob? job;

  const _ChapterDownloadAction({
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

class _ReviewsTab extends StatelessWidget {
  final AsyncValue<List<ReviewEntity>> reviewsAsync;
  final VoidCallback onWriteReview;

  const _ReviewsTab({
    required this.reviewsAsync,
    required this.onWriteReview,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onWriteReview,
              icon: const Icon(Icons.rate_review_outlined),
              label: const Text('Escrever ou editar minha review (kind 35003)'),
            ),
          ),
        ),
        Expanded(
          child: reviewsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('Erro: $err')),
            data: (reviews) {
              if (reviews.isEmpty) {
                return const Center(
                  child: Text('Nenhuma review publicada ainda.'),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: reviews.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final review = reviews[index];
                  final body = Text(review.content);
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  Nip19Helper.formatShortPubKey(
                                    review.authorPubKey,
                                  ),
                                  style: Theme.of(context).textTheme.labelMedium,
                                ),
                              ),
                              Chip(
                                avatar: const Icon(Icons.star, size: 15),
                                label: Text(
                                  '${review.normalizedScore10.toStringAsFixed(1)}/10',
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (review.hasSpoilerWarning)
                            SpoilerShield(
                              warning: review.spoilerWarning!,
                              child: body,
                            )
                          else
                            body,
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _WorkDiscussionTab extends ConsumerStatefulWidget {
  final AddressableCoordinate workCoordinate;
  final AsyncValue<List<dynamic>> commentsAsync;

  const _WorkDiscussionTab({
    required this.workCoordinate,
    required this.commentsAsync,
  });

  @override
  ConsumerState<_WorkDiscussionTab> createState() => _WorkDiscussionTabState();
}

class _WorkDiscussionTabState extends ConsumerState<_WorkDiscussionTab> {
  final _textController = TextEditingController();
  bool _spoiler = false;
  bool _sending = false;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para comentar.'),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await ref.read(workRepositoryProvider).publishComment(
        rootAddress: widget.workCoordinate,
        content: text,
        signer: session.signer!,
        spoilerWarning: _spoiler ? 'Spoiler da obra' : null,
      );
      _textController.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar comentário: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commentsAsync = ref.watch(
      addressCommentsProvider(widget.workCoordinate),
    );

    return Column(
      children: [
        Expanded(
          child: commentsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('Erro: $err')),
            data: (comments) {
              if (comments.isEmpty) {
                return const Center(
                  child: Text('Inicie a discussão sobre esta obra (NIP-22).'),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: comments.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final c = comments[index];
                  final body = Text(c.content);
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            Nip19Helper.formatShortPubKey(c.authorPubKey),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          const SizedBox(height: 6),
                          if (c.hasSpoilerWarning)
                            SpoilerShield(
                              warning: c.spoilerWarning!,
                              child: body,
                            )
                          else
                            body,
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Spoiler'),
                  selected: _spoiler,
                  onSelected: (v) => setState(() => _spoiler = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: const InputDecoration(
                      hintText: 'Escrever comentário...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _submit,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ReviewComposerSheet extends ConsumerStatefulWidget {
  final WorkEntity work;

  const _ReviewComposerSheet({required this.work});

  @override
  ConsumerState<_ReviewComposerSheet> createState() =>
      _ReviewComposerSheetState();
}

class _ReviewComposerSheetState extends ConsumerState<_ReviewComposerSheet> {
  final _contentController = TextEditingController();
  double _rating = 8.0;
  ReviewVerdict _verdict = ReviewVerdict.recommended;
  bool _hasSpoiler = false;
  bool _submitting = false;

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para avaliar.'),
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final review = ReviewEntity(
        id: '',
        coordinate: AddressableCoordinate(
          kind: NostrKinds.daoStreamReview,
          pubkey: session.pubKeyHex!,
          identifier: 'review:${widget.work.coordinate.toTagValue()}',
        ),
        workCoordinate: widget.work.coordinate,
        externalIds: widget.work.externalIds,
        authorPubKey: session.pubKeyHex!,
        rating: _rating,
        verdict: _verdict,
        content: _contentController.text.trim(),
        spoilerWarning: _hasSpoiler ? 'Contém spoilers' : null,
        createdAt: DateTime.now().toUtc(),
      );
      await ref.read(workRepositoryProvider).publishReview(
        review: review,
        signer: session.signer!,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Falha ao publicar review: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Avaliar ${widget.work.title}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text('Nota: ${_rating.toStringAsFixed(1)}/10'),
              Expanded(
                child: Slider(
                  value: _rating,
                  min: 0,
                  max: 10,
                  divisions: 20,
                  onChanged: (v) => setState(() => _rating = v),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Recomendo'),
                selected: _verdict == ReviewVerdict.recommended,
                onSelected: (_) =>
                    setState(() => _verdict = ReviewVerdict.recommended),
              ),
              ChoiceChip(
                label: const Text('Misto'),
                selected: _verdict == ReviewVerdict.mixed,
                onSelected: (_) =>
                    setState(() => _verdict = ReviewVerdict.mixed),
              ),
              ChoiceChip(
                label: const Text('Não recomendo'),
                selected: _verdict == ReviewVerdict.notRecommended,
                onSelected: (_) =>
                    setState(() => _verdict = ReviewVerdict.notRecommended),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _contentController,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: 'Escreva sua análise sobre arte, enredo, personagens...',
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Contém spoilers (NIP-36)'),
            value: _hasSpoiler,
            onChanged: (v) => setState(() => _hasSpoiler = v),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submitting ? null : _publish,
              child: Text(_submitting ? 'Publicando...' : 'Publicar review'),
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/services/device_hardware_service.dart';
import '../../data/services/external_url_launcher.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/work_detail_controller.dart';
import '../utils/chapter_grouping.dart';
import '../widgets/native_ad_card.dart';
import '../widgets/post_composer_sheet.dart';
import '../widgets/qr_code_sheet.dart';
import '../widgets/work_detail/work_chapters_tab.dart';
import '../widgets/work_detail/work_discussion_tab.dart';
import '../widgets/work_detail/work_reviews_tab.dart';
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
      builder: (_) => WorkReviewComposerSheet(work: widget.work),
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
              IconButton(
                tooltip: 'QR Code da obra',
                icon: const Icon(Icons.qr_code_2_rounded),
                onPressed: () => showWorkQrSheet(context, ref, work: work),
              ),
              IconButton(
                tooltip: 'Compartilhar obra',
                icon: const Icon(Icons.share_outlined),
                onPressed: () async {
                  final daoLink = DaoStreamDeepLink.buildWorkUri(
                    work.coordinate,
                  );
                  final nostrRef = DaoStreamDeepLink.buildWorkNostrUri(
                    work.coordinate,
                  );
                  final text =
                      '${work.title} (${work.workType.name.toUpperCase()}) no DaoStream\n'
                      '$daoLink\n$nostrRef';
                  final openedNative = await ref
                      .read(deviceHardwareServiceProvider)
                      .shareText(text: text, subject: work.title);
                  if (!openedNative && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Referência da obra copiada para compartilhar.',
                        ),
                      ),
                    );
                  }
                },
              ),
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
                            cacheWidth: 180,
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
                                        cacheWidth: 320,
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
                    WorkDetailAffiliateCard(
                      workSlug: work.id,
                      workTitle: work.title,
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
            WorkChaptersTab(
              work: work,
              chaptersAsync: chaptersAsync,
              readChapters: progress?.readChapters ?? const {},
              currentUserPubKey: authSession?.pubKeyHex?.toLowerCase(),
              onOpenExternalUrl: _openExternalUrl,
            ),
            WorkReviewsTab(
              reviewsAsync: reviewsAsync,
              onWriteReview: _openReviewComposer,
            ),
            WorkDiscussionTab(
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

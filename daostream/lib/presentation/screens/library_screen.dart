import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/reading_list.dart';
import '../../domain/entities/reading_progress.dart';
import '../../domain/entities/work.dart';
import '../controllers/library_controller.dart';
import '../controllers/offline_download_controller.dart';
import '../widgets/reading_stats_card.dart';
import '../widgets/work_card.dart';
import 'downloads_screen.dart';
import 'reading_history_screen.dart';
import 'work_detail_screen.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  static const _tabs = <ReadingListCategory>[
    ReadingListCategory.reading,
    ReadingListCategory.planToRead,
    ReadingListCategory.completed,
    ReadingListCategory.onHold,
    ReadingListCategory.dropped,
    ReadingListCategory.favorites,
  ];

  List<({WorkEntity work, ReadingProgressEntity progress})> _recentReads(
    LibraryState library,
  ) {
    final entries = <({WorkEntity work, ReadingProgressEntity progress})>[];
    for (final progress in library.progressByWorkKey.values) {
      if (progress.lastChapterNumber == null) continue;
      final coord = progress.workCoordinate;
      final work =
          library.findWorkByCoordinate(coord) ??
          WorkEntity(
            id: coord.identifier,
            coordinate: coord,
            creatorPubKey: coord.pubkey,
            title: coord.identifier,
            updatedAt: progress.updatedAt,
          );
      entries.add((work: work, progress: progress));
    }
    entries.sort((a, b) => b.progress.updatedAt.compareTo(a.progress.updatedAt));
    return entries.take(8).toList(growable: false);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryControllerProvider);
    final downloads = ref.watch(offlineDownloadControllerProvider);
    final recentReads = _recentReads(library);
    final badgeCount =
        downloads.totalDownloadedChapters + downloads.activeJobsCount;

    return DefaultTabController(
      length: _tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Minha Biblioteca'),
          actions: [
            IconButton(
              tooltip: 'Histórico e Sequência de leitura',
              icon: const Icon(Icons.history_rounded),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReadingHistoryScreen(),
                  ),
                );
              },
            ),
            IconButton(
              tooltip: 'Compartilhar lista pública',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => showShareReadingListSheet(context),
            ),
            IconButton(
              tooltip: 'Downloads offline',
              icon: Badge(
                isLabelVisible: badgeCount > 0,
                label: Text('$badgeCount'),
                child: const Icon(Icons.download_for_offline_outlined),
              ),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const DownloadsScreen(),
                  ),
                );
              },
            ),
            if (library.isSyncingRemote)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                tooltip: 'Sincronizar listas e progresso',
                icon: const Icon(Icons.sync),
                onPressed: () => ref
                    .read(libraryControllerProvider.notifier)
                    .refreshFromRelays(),
              ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: _tabs
                .map(
                  (cat) => Tab(
                    text: '${cat.defaultTitle} (${library.worksIn(cat).length})',
                  ),
                )
                .toList(growable: false),
          ),
        ),
        body: Column(
          children: [
            if (recentReads.isNotEmpty)
              _ContinueReadingStrip(items: recentReads),
            Expanded(
              child: TabBarView(
                children: _tabs.map((cat) {
                  final works = library.worksIn(cat);
                  if (works.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bookmarks_outlined,
                              size: 46,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Nenhuma obra em "${cat.defaultTitle}".',
                              style: Theme.of(context).textTheme.titleMedium,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Explore o catálogo e adicione obras às suas listas de leitura.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return LayoutBuilder(
                    builder: (context, constraints) {
                      final crossAxisCount = constraints.maxWidth >= 900
                          ? 5
                          : constraints.maxWidth >= 600
                          ? 3
                          : 2;
                      return GridView.builder(
                        padding: const EdgeInsets.all(12),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.65,
                        ),
                        itemCount: works.length,
                        itemBuilder: (context, index) {
                          final work = works[index];
                          final progress = library.progressFor(work.coordinate);
                          final badge = progress?.lastChapterNumber != null
                              ? (progress!.readChapters.isNotEmpty
                                    ? 'Cap. ${progress.lastChapterNumber} • ${progress.readChapters.length} lidos'
                                    : 'Cap. ${progress.lastChapterNumber}')
                              : null;
                          return WorkCard(
                            key: ValueKey('${cat.name}:${work.canonicalKey}'),
                            work: work,
                            badgeText: badge,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => WorkDetailScreen(work: work),
                                ),
                              );
                            },
                          );
                        },
                      );
                    },
                  );
                }).toList(growable: false),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContinueReadingStrip extends StatelessWidget {
  final List<({WorkEntity work, ReadingProgressEntity progress})> items;

  const _ContinueReadingStrip({required this.items});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.play_circle_outline,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'Continuar lendo',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 62,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final entry = items[index];
                final work = entry.work;
                final progress = entry.progress;
                final subtitle =
                    'Cap. ${progress.lastChapterNumber}${progress.currentPage > 0 ? ' • Pág. ${progress.currentPage + 1}' : ''}';
                return SizedBox(
                  width: 220,
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => WorkDetailScreen(work: work),
                          ),
                        );
                      },
                      child: Row(
                        children: [
                          SizedBox(
                            width: 44,
                            height: double.infinity,
                            child: work.coverUrl.isNotEmpty
                                ? Image.network(
                                    work.coverUrl,
                                    fit: BoxFit.cover,
                                    cacheWidth: 160,
                                    errorBuilder: (_, _, _) => Container(
                                      color: theme
                                          .colorScheme
                                          .surfaceContainerHigh,
                                      child: const Icon(
                                        Icons.auto_stories_outlined,
                                        size: 18,
                                      ),
                                    ),
                                  )
                                : Container(
                                    color:
                                        theme.colorScheme.surfaceContainerHigh,
                                    child: const Icon(
                                      Icons.auto_stories_outlined,
                                      size: 18,
                                    ),
                                  ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    work.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.primary,
                                    ),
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
              },
            ),
          ),
        ],
      ),
    );
  }
}

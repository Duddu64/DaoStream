import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/reading_list.dart';
import '../controllers/library_controller.dart';
import '../widgets/work_card.dart';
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryControllerProvider);

    return DefaultTabController(
      length: _tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Minha Biblioteca (NIP-51)'),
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
        body: TabBarView(
          children: _tabs.map((cat) {
            final works = library.worksIn(cat);
            if (works.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.bookmarks_outlined, size: 48),
                      const SizedBox(height: 12),
                      Text(
                        'Nenhuma obra em "${cat.defaultTitle}".',
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Explore o catálogo e adicione obras às suas listas de leitura.',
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
                    childAspectRatio: 0.56,
                  ),
                  itemCount: works.length,
                  itemBuilder: (context, index) {
                    final work = works[index];
                    final progress = library.progressFor(work.coordinate);
                    return WorkCard(
                      key: ValueKey('${cat.name}:${work.canonicalKey}'),
                      work: work,
                      badgeText: progress?.lastChapterNumber != null
                          ? 'Cap. ${progress!.lastChapterNumber}'
                          : null,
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
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/genre_taxonomy.dart';
import '../../domain/entities/work.dart';
import '../controllers/catalog_controller.dart';
import '../controllers/library_controller.dart';
import '../widgets/work_card.dart';
import 'publish_work_screen.dart';
import 'work_detail_screen.dart';

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});

  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(catalogFilterProvider);
    final worksAsync = ref.watch(filteredCatalogWorksProvider);
    final library = ref.watch(libraryControllerProvider);
    final genres = GenreTaxonomy.allCanonicalGenres();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Explorar Catálogo'),
        actions: [
          if (filter.hasActiveFilters)
            TextButton(
              onPressed: () {
                _searchController.clear();
                ref.read(catalogFilterProvider.notifier).clearAll();
              },
              child: const Text('Limpar filtros'),
            ),
          IconButton(
            tooltip: 'Sincronizar catálogo',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.read(catalogWorksProvider.notifier).refresh(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const PublishWorkScreen()),
          );
        },
        icon: const Icon(Icons.add),
        label: const Text('Nova obra'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Buscar obra, título alternativo, autor ou gênero...',
                suffixIcon: filter.query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _searchController.clear();
                          ref
                              .read(catalogFilterProvider.notifier)
                              .setQuery('');
                        },
                      )
                    : null,
              ),
              onChanged: (value) =>
                  ref.read(catalogFilterProvider.notifier).setQuery(value),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                ChoiceChip(
                  label: const Text('Todos'),
                  selected: filter.workType == null,
                  onSelected: (_) => ref
                      .read(catalogFilterProvider.notifier)
                      .setWorkType(null),
                ),
                const SizedBox(width: 6),
                for (final type in WorkType.values) ...[
                  ChoiceChip(
                    label: Text(type.name.toUpperCase()),
                    selected: filter.workType == type,
                    onSelected: (_) => ref
                        .read(catalogFilterProvider.notifier)
                        .setWorkType(type),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: genres.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, idx) {
                final genre = genres[idx];
                final selected = filter.genreSlug == genre.id;
                return FilterChip(
                  label: Text(genre.name),
                  selected: selected,
                  onSelected: (_) => ref
                      .read(catalogFilterProvider.notifier)
                      .setGenre(selected ? null : genre.id),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: worksAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Erro ao carregar catálogo: $err'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => ref.invalidate(catalogWorksProvider),
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              ),
              data: (works) {
                if (works.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.explore_outlined, size: 48),
                          const SizedBox(height: 12),
                          Text(
                            filter.hasActiveFilters
                                ? 'Nenhuma obra corresponde aos filtros.'
                                : 'Nenhuma obra (kind 35001) encontrada nos relays ainda.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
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
                    return RefreshIndicator(
                      onRefresh: () =>
                          ref.read(catalogWorksProvider.notifier).refresh(),
                      child: GridView.builder(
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
                            key: ValueKey(work.canonicalKey),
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
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

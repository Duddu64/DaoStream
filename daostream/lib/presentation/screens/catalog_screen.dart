import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/genre_taxonomy.dart';
import '../../domain/entities/work.dart';
import '../controllers/catalog_controller.dart';
import '../controllers/library_controller.dart';
import '../widgets/native_ad_card.dart';
import '../widgets/skeleton_loader.dart';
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
  final _scrollController = ScrollController();
  Timer? _searchDebounce;
  bool _loadingMore = false;
  bool _searchingRemote = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      ref.read(catalogFilterProvider.notifier).setQuery('');
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      ref.read(catalogFilterProvider.notifier).setQuery(value);
    });
  }

  void _onScroll() {
    if (_loadingMore || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 300) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    final notifier = ref.read(catalogWorksProvider.notifier);
    if (_loadingMore || !notifier.hasMore) return;
    setState(() => _loadingMore = true);
    try {
      await notifier.loadMore();
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _searchRemoteNip50(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || _searchingRemote) return;
    setState(() => _searchingRemote = true);
    try {
      final count = await ref
          .read(catalogWorksProvider.notifier)
          .searchRemoteNip50(trimmed);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'NIP-50: $count obra(s) encontrada(s) nos relays para "$trimmed".'
                : 'NIP-50: nenhuma nova obra encontrada nos relays para "$trimmed".',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _searchingRemote = false);
    }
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
              textInputAction: TextInputAction.search,
              onSubmitted: _searchRemoteNip50,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Buscar obra, título alternativo, autor ou gênero...',
                suffixIcon: filter.query.isNotEmpty
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Buscar nos relays (NIP-50)',
                            icon: _searchingRemote
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.travel_explore),
                            onPressed: _searchingRemote
                                ? null
                                : () => _searchRemoteNip50(filter.query),
                          ),
                          IconButton(
                            tooltip: 'Limpar busca',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _searchDebounce?.cancel();
                              _searchController.clear();
                              ref
                                  .read(catalogFilterProvider.notifier)
                                  .setQuery('');
                            },
                          ),
                        ],
                      )
                    : null,
              ),
              onChanged: _onSearchChanged,
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                FilterChip(
                  avatar: Icon(
                    Icons.verified_rounded,
                    size: 16,
                    color: filter.curatedOnly
                        ? Theme.of(context).colorScheme.onPrimaryContainer
                        : Theme.of(context).colorScheme.primary,
                  ),
                  label: const Text('Curado'),
                  selected: filter.curatedOnly,
                  onSelected: (selected) => ref
                      .read(catalogFilterProvider.notifier)
                      .setCuratedOnly(selected),
                ),
                const SizedBox(width: 6),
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
          const CatalogBannerAdSlot(),
          Expanded(
            child: worksAsync.when(
              loading: () => const CatalogSkeletonGrid(),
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
                          if (filter.query.trim().isNotEmpty) ...[
                            const SizedBox(height: 12),
                            FilledButton.tonalIcon(
                              onPressed: _searchingRemote
                                  ? null
                                  : () => _searchRemoteNip50(filter.query),
                              icon: const Icon(Icons.travel_explore),
                              label: Text(
                                _searchingRemote
                                    ? 'Buscando nos relays...'
                                    : 'Buscar "${filter.query.trim()}" nos relays (NIP-50)',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                return LayoutBuilder(
                  builder: (context, constraints) {
                    // Grade densa estilo Instagram Explore (3 colunas mobile, 4 tablet, 6 desktop)
                    final crossAxisCount = constraints.maxWidth >= 1000
                        ? 6
                        : constraints.maxWidth >= 640
                        ? 4
                        : 3;
                    return RefreshIndicator(
                      onRefresh: () =>
                          ref.read(catalogWorksProvider.notifier).refresh(),
                      child: Column(
                        children: [
                          Expanded(
                            child: GridView.builder(
                              controller: _scrollController,
                              padding: const EdgeInsets.all(6),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: crossAxisCount,
                                    mainAxisSpacing: 6,
                                    crossAxisSpacing: 6,
                                    childAspectRatio: 0.68,
                                  ),
                              itemCount: works.length,
                              itemBuilder: (context, index) {
                                final work = works[index];
                                final progress = library.progressFor(
                                  work.coordinate,
                                );
                                return WorkCard(
                                  key: ValueKey(work.canonicalKey),
                                  work: work,
                                  badgeText:
                                      progress?.lastChapterNumber != null
                                      ? 'Cap. ${progress!.lastChapterNumber}'
                                      : null,
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) =>
                                            WorkDetailScreen(work: work),
                                      ),
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                          if (_loadingMore)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                        ],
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

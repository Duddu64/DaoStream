import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/genre_taxonomy.dart';
import '../../domain/entities/work.dart';
import '../controllers/catalog_controller.dart';
import '../controllers/library_controller.dart';
import '../utils/catalog_discovery.dart';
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

  void _openWork(WorkEntity work) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => WorkDetailScreen(work: work)),
    );
  }

  Future<void> _openAdvancedFiltersSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _AdvancedCatalogFiltersSheet(),
    );
  }

  Widget _buildWorkCard(
    WorkEntity work, {
    required LibraryState library,
    required ({double average, int count}) rating,
    bool enableHero = true,
    int? rankNumber,
  }) {
    final badge = CatalogDiscoveryEngine.resolveLibraryBadge(work, library);
    return WorkCard(
      key: ValueKey(
        enableHero ? work.canonicalKey : 'strip_${rankNumber ?? 0}_${work.canonicalKey}',
      ),
      work: work,
      badgeText: badge.progressText,
      libraryStatusLabel: badge.statusLabel,
      libraryStatusColor: badge.statusColor,
      isFavorite: badge.isFavorite,
      ratingScore: rating.count > 0 ? rating.average : null,
      rankNumber: rankNumber,
      enableHero: enableHero,
      onTap: () => _openWork(work),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(catalogFilterProvider);
    final worksAsync = ref.watch(filteredCatalogWorksProvider);
    final discovery = ref.watch(catalogDiscoverySectionsProvider);
    final library = ref.watch(libraryControllerProvider);
    final store = ref.watch(localEventStoreProvider);
    final genres = GenreTaxonomy.allCanonicalGenres();
    final advCount = filter.advancedFilterCount;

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
            tooltip: 'Filtros avançados e ordenação',
            icon: Badge(
              isLabelVisible: advCount > 0,
              label: Text('$advCount'),
              child: const Icon(Icons.tune_rounded),
            ),
            onPressed: _openAdvancedFiltersSheet,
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
                FilterChip(
                  label: const Text('PT-BR'),
                  selected: filter.languageCode == 'pt-br',
                  onSelected: (sel) => ref
                      .read(catalogFilterProvider.notifier)
                      .setLanguageCode(sel ? 'pt-br' : null),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('EN'),
                  selected: filter.languageCode == 'en',
                  onSelected: (sel) => ref
                      .read(catalogFilterProvider.notifier)
                      .setLanguageCode(sel ? 'en' : null),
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
          const SizedBox(height: 4),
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

                final showDiscoveryStrips = !filter.hasActiveFilters;
                final showTrendingStrip =
                    showDiscoveryStrips && discovery.trending.length >= 3;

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
                      child: CustomScrollView(
                        controller: _scrollController,
                        slivers: [
                          if (showDiscoveryStrips &&
                              discovery.recommendations.isNotEmpty)
                            SliverToBoxAdapter(
                              child: _DiscoveryStrip(
                                icon: Icons.auto_awesome_rounded,
                                title: 'Recomendados para você',
                                subtitle:
                                    'Porque você lê ${discovery.recommendations.basedOnGenres.join(' • ')}',
                                itemCount:
                                    discovery.recommendations.works.length,
                                itemBuilder: (_, idx) {
                                  final w =
                                      discovery.recommendations.works[idx];
                                  return _buildWorkCard(
                                    w,
                                    library: library,
                                    rating: store.getWorkRatingSummary(
                                      w.coordinate,
                                    ),
                                    enableHero: false,
                                  );
                                },
                              ),
                            ),
                          if (showTrendingStrip)
                            SliverToBoxAdapter(
                              child: _DiscoveryStrip(
                                icon: Icons.local_fire_department_rounded,
                                iconColor: Colors.deepOrange,
                                title: 'Em Alta na Comunidade',
                                subtitle:
                                    'Destaques por avaliações, capítulos e atividade',
                                itemCount: discovery.trending.length,
                                itemBuilder: (_, idx) {
                                  final w = discovery.trending[idx];
                                  return _buildWorkCard(
                                    w,
                                    library: library,
                                    rating: store.getWorkRatingSummary(
                                      w.coordinate,
                                    ),
                                    enableHero: false,
                                    rankNumber: idx < 3 ? idx + 1 : null,
                                  );
                                },
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      filter.hasActiveFilters
                                          ? 'Resultados (${works.length})'
                                          : 'Catálogo Completo (${works.length})',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                  ),
                                  ActionChip(
                                    avatar: const Icon(
                                      Icons.sort_rounded,
                                      size: 15,
                                    ),
                                    label: Text(
                                      filter.sortOrder.label,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: _openAdvancedFiltersSheet,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(6, 4, 6, 84),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: crossAxisCount,
                                    mainAxisSpacing: 6,
                                    crossAxisSpacing: 6,
                                    childAspectRatio: 0.68,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  final work = works[index];
                                  return _buildWorkCard(
                                    work,
                                    library: library,
                                    rating: store.getWorkRatingSummary(
                                      work.coordinate,
                                    ),
                                  );
                                },
                                childCount: works.length,
                              ),
                            ),
                          ),
                          if (_loadingMore)
                            const SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Center(
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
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

class _DiscoveryStrip extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final int itemCount;
  final Widget Function(BuildContext, int) itemBuilder;

  const _DiscoveryStrip({
    required this.icon,
    this.iconColor,
    required this.title,
    required this.subtitle,
    required this.itemCount,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(icon, size: 18, color: iconColor ?? cs.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
          const SizedBox(height: 8),
          SizedBox(
            height: 192,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: itemCount,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, idx) => SizedBox(
                width: 128,
                child: itemBuilder(ctx, idx),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdvancedCatalogFiltersSheet extends ConsumerWidget {
  const _AdvancedCatalogFiltersSheet();

  String _statusLabel(WorkStatus status) {
    return switch (status) {
      WorkStatus.ongoing => 'Em andamento',
      WorkStatus.completed => 'Concluído',
      WorkStatus.hiatus => 'Hiato',
      WorkStatus.cancelled => 'Cancelado',
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(catalogFilterProvider);
    final notifier = ref.read(catalogFilterProvider.notifier);
    final theme = Theme.of(context);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Filtros avançados & Ordenação',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (filter.hasActiveFilters)
                  TextButton(
                    onPressed: notifier.clearAll,
                    child: const Text('Resetar'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Ordenar por', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final order in CatalogSortOrder.values)
                  ChoiceChip(
                    label: Text(order.label),
                    selected: filter.sortOrder == order,
                    onSelected: (_) => notifier.setSortOrder(order),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text('Idioma disponível', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Todos'),
                  selected: filter.languageCode == null,
                  onSelected: (_) => notifier.setLanguageCode(null),
                ),
                ChoiceChip(
                  label: const Text('Português (PT-BR)'),
                  selected: filter.languageCode == 'pt-br',
                  onSelected: (_) => notifier.setLanguageCode('pt-br'),
                ),
                ChoiceChip(
                  label: const Text('Inglês (EN)'),
                  selected: filter.languageCode == 'en',
                  onSelected: (_) => notifier.setLanguageCode('en'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text('Status da publicação', style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Qualquer'),
                  selected: filter.status == null,
                  onSelected: (_) => notifier.setStatus(null),
                ),
                for (final st in WorkStatus.values)
                  ChoiceChip(
                    label: Text(_statusLabel(st)),
                    selected: filter.status == st,
                    onSelected: (_) => notifier.setStatus(st),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ocultar obras que já tenho na biblioteca'),
              subtitle: const Text(
                'Ideal para descobrir títulos novos sem repetir o que você já lê',
              ),
              value: filter.hideInLibrary,
              onChanged: notifier.setHideInLibrary,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Aplicar filtros'),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/monetization.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/catalog_controller.dart';
import '../controllers/chapter_updates_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/notifications_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/theme_controller.dart';
import '../widgets/native_ad_card.dart';
import '../widgets/post_card.dart';
import '../widgets/post_composer_sheet.dart';
import '../widgets/report_content_sheet.dart';
import '../widgets/skeleton_loader.dart';
import '../widgets/user_search_sheet.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import 'reader_screen.dart';
import 'reels_screen.dart';
import 'theme_factory_screen.dart';
import 'work_detail_screen.dart';

class FeedScreen extends ConsumerStatefulWidget {
  const FeedScreen({super.key});

  @override
  ConsumerState<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends ConsumerState<FeedScreen> {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  bool _showSearchBar = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _toggleSearchBar() {
    setState(() => _showSearchBar = !_showSearchBar);
    if (!_showSearchBar) {
      _searchDebounce?.cancel();
      _searchController.clear();
      ref.read(feedSearchQueryProvider.notifier).clear();
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      ref.read(feedSearchQueryProvider.notifier).setQuery(value);
    });
  }

  void _onScroll() {
    if (_loadingMore || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 280) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    final notifier = ref.read(manhuaFeedProvider.notifier);
    if (_loadingMore || !notifier.hasMore) return;
    setState(() => _loadingMore = true);
    try {
      await notifier.loadMore();
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openComposer(BuildContext context) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const PostComposerSheet(),
    );
  }

  Future<void> _reportPost(BuildContext context, PostEntity post) async {
    final result = await showReportContentSheet(
      context,
      targetLabel: 'post',
      targetPubKey: post.authorPubKey,
      targetEventId: post.id,
    );
    if (result == null || !context.mounted) return;
    if (result.alsoMuteAuthor) {
      await _muteAuthor(context, post.authorPubKey);
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Denúncia NIP-56 (${result.category.wireValue}) enviada aos relays.',
        ),
      ),
    );
  }

  Future<void> _muteAuthor(BuildContext context, String authorPubKey) async {
    ref.read(mutedPubKeysProvider.notifier).mutePubKey(authorPubKey);
    final muted = ref.read(mutedPubKeysProvider);
    final mutedWords = ref.read(appPreferencesProvider).mutedWords;

    final session = ref.read(authControllerProvider).value;
    if (session != null && session.isAuthenticated) {
      try {
        await ref.read(libraryRepositoryProvider).saveMuteList(
          muteList: MuteListEntity(
            ownerPubKey: session.pubKeyHex!,
            mutedPubKeys: muted,
            mutedWords: mutedWords,
            updatedAt: DateTime.now().toUtc(),
          ),
          signer: session.signer!,
        );
      } catch (e) {
        ref.read(appLoggerProvider).warning(
          'FeedScreen',
          'Failed to publish NIP-51 mute list to relays',
          error: e,
        );
      }
    }

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Autor silenciado (NIP-51).')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final feedAsync = ref.watch(filteredFeedPostsProvider);
    final mode = ref.watch(feedTimelineModeProvider);
    final activeHashtag = ref.watch(activeHashtagFilterProvider);
    final searchQuery = ref.watch(feedSearchQueryProvider);
    final unreadCount = ref.watch(unreadNotificationsCountProvider);
    final unreadDmCount = ref.watch(unreadDirectMessagesCountProvider);
    final icons = ref.watch(daoIconsProvider);
    final ringColors = ref.watch(
      daoThemeConfigProvider.select(
        (cfg) => (cfg.primaryColor, cfg.secondaryColor),
      ),
    );
    final libraryProgress = ref.watch(
      libraryControllerProvider.select((s) => s.progressByWorkKey),
    );
    final libraryState = ref.read(libraryControllerProvider);
    final chapterAlerts = ref.watch(
      chapterUpdatesControllerProvider.select((s) => s.alerts),
    );
    final feedAds = ref.watch(
      monetizationControllerProvider.select(
        (m) => m.shouldShowAds
            ? m.adsFor(AdPlacement.feedInline)
            : const <NativeAdItem>[],
      ),
    );
    final adFrequency = ref.watch(
      monetizationControllerProvider.select(
        (m) => m.entitlement.adFrequencyPosts,
      ),
    );
    final catalogWorks = ref.watch(catalogWorksProvider).value ?? const [];

    // Prioriza nos Stories:
    // 1. Obras da biblioteca com novos capítulos não lidos (Story automático com badge Cap. X);
    // 2. Obras em leitura recente;
    // 3. Destaques do catálogo.
    final highlightWorks = <WorkEntity>[];
    final seenCoords = <String>{};
    for (final alert in chapterAlerts) {
      if (seenCoords.add(alert.work.canonicalKey)) {
        highlightWorks.add(alert.work);
      }
    }
    for (final progress in libraryProgress.values) {
      final found = libraryState.findWorkByCoordinate(progress.workCoordinate);
      if (found != null && seenCoords.add(found.canonicalKey)) {
        highlightWorks.add(found);
      }
    }
    for (final work in catalogWorks.take(12)) {
      if (seenCoords.add(work.canonicalKey)) {
        highlightWorks.add(work);
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DaoStreamBrandMark(size: 26),
            SizedBox(width: 10),
            Text('DaoStream'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Buscar no feed',
            icon: Icon(
              _showSearchBar
                  ? Icons.search_off_rounded
                  : Icons.search_rounded,
            ),
            onPressed: _toggleSearchBar,
          ),
          IconButton(
            tooltip: 'Buscar usuários',
            icon: const Icon(Icons.person_search_outlined),
            onPressed: () => showUserSearchSheet(context),
          ),
          IconButton(
            tooltip: 'Theme Factory',
            icon: Icon(icons.themeFactory),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ThemeFactoryScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Notificações',
            icon: unreadCount > 0
                ? Badge(
                    label: Text(unreadCount > 99 ? '99+' : '$unreadCount'),
                    child: Icon(icons.notifications),
                  )
                : Icon(icons.notifications),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const NotificationsScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Mensagens privadas (NIP-17)',
            icon: unreadDmCount > 0
                ? Badge(
                    label: Text(unreadDmCount > 99 ? '99+' : '$unreadDmCount'),
                    child: Icon(icons.messages),
                  )
                : Icon(icons.messages),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const MessagesScreen()),
              );
            },
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            children: [
              // Faixa horizontal estilo Stories (Novo Post + Novos Capítulos / Destaques)
              _StoriesHighlightsBar(
                works: highlightWorks.take(12).toList(growable: false),
                alertsByWorkKey: {
                  for (final alert in chapterAlerts)
                    alert.work.canonicalKey: alert,
                },
                ringColors: [ringColors.$1, ringColors.$2],
                onCreatePost: () => _openComposer(context),
                onOpenReels: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ReelsScreen(),
                    ),
                  );
                },
                onOpenChapterAlert: (alert) {
                  ref
                      .read(chapterUpdatesControllerProvider.notifier)
                      .markChapterSeen(alert.chapterCoordKey);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ReaderScreen(
                        work: alert.work,
                        chapter: alert.latestChapter,
                        allChapters: alert.allChapters,
                      ),
                    ),
                  );
                },
              ),
              if (_showSearchBar)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: TextField(
                    key: const Key('feed_search_field'),
                    controller: _searchController,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: 'Buscar posts, #hashtags ou obras...',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: searchQuery.isNotEmpty ||
                              _searchController.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Limpar busca',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchDebounce?.cancel();
                                _searchController.clear();
                                ref
                                    .read(feedSearchQueryProvider.notifier)
                                    .clear();
                                setState(() {});
                              },
                            )
                          : null,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<FeedTimelineMode>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: const [
                      ButtonSegment(
                        value: FeedTimelineMode.global,
                        label: Text('Global'),
                        icon: Icon(Icons.public, size: 16),
                      ),
                      ButtonSegment(
                        value: FeedTimelineMode.trending,
                        label: Text('Em Alta'),
                        icon: Icon(Icons.local_fire_department_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: FeedTimelineMode.following,
                        label: Text('Seguindo'),
                        icon: Icon(Icons.people_outline, size: 16),
                      ),
                    ],
                    selected: {mode},
                    onSelectionChanged: (selection) {
                      ref
                          .read(feedTimelineModeProvider.notifier)
                          .setMode(selection.first);
                    },
                  ),
                ),
              ),
              if (activeHashtag != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                  child: Row(
                    children: [
                      InputChip(
                        avatar: const Icon(Icons.tag, size: 16),
                        label: Text('Filtrando por #$activeHashtag'),
                        onDeleted: () => ref
                            .read(activeHashtagFilterProvider.notifier)
                            .clear(),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: feedAsync.when(
                  loading: () => const FeedSkeletonList(),
                  error: (err, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.cloud_off, size: 48),
                          const SizedBox(height: 12),
                          Text(
                            'Não foi possível carregar o feed.',
                            style: Theme.of(context).textTheme.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '$err',
                            style: Theme.of(context).textTheme.bodySmall,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () => ref.invalidate(manhuaFeedProvider),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  data: (List<PostEntity> posts) {
                    if (posts.isEmpty) {
                      return RefreshIndicator(
                        onRefresh: () =>
                            ref.read(manhuaFeedProvider.notifier).refresh(),
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            SizedBox(
                              height: MediaQuery.sizeOf(context).height * 0.45,
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.menu_book_outlined,
                                        size: 46,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        searchQuery.trim().isNotEmpty
                                            ? 'Nenhum post corresponde à busca.'
                                            : mode == FeedTimelineMode.following
                                            ? 'Nenhum post das contas que você segue.'
                                            : 'Nenhum post encontrado ainda.',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        searchQuery.trim().isNotEmpty
                                            ? 'Limpe o filtro de busca ou tente outras palavras-chave.'
                                            : mode == FeedTimelineMode.following
                                            ? 'Conecte sua conta no Perfil ou mude para o feed Global.'
                                            : 'Puxe para atualizar ou toque em + para publicar.',
                                        textAlign: TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    final hasMore = ref
                        .read(manhuaFeedProvider.notifier)
                        .hasMore;

                    return RefreshIndicator(
                      onRefresh: () =>
                          ref.read(manhuaFeedProvider.notifier).refresh(),
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 24),
                        itemCount: posts.length + 1,
                        itemBuilder: (context, index) {
                          if (index == posts.length) {
                            if (_loadingMore) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                              );
                            }
                            if (!hasMore) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: Center(
                                  child: Text(
                                    'Você chegou ao fim dos posts carregados.',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ),
                              );
                            }
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Center(
                                child: TextButton.icon(
                                  onPressed: _loadMore,
                                  icon: const Icon(Icons.history),
                                  label: const Text('Carregar posts anteriores'),
                                ),
                              ),
                            );
                          }

                          final post = posts[index];
                          final showAdAfter =
                              feedAds.isNotEmpty &&
                              adFrequency > 0 &&
                              (index + 1) % adFrequency == 0;
                          final postWidget = RepaintBoundary(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: PostCard(
                                key: ValueKey(post.id),
                                post: post,
                                onMuteAuthor: () =>
                                    _muteAuthor(context, post.authorPubKey),
                                onReport: () => _reportPost(context, post),
                              ),
                            ),
                          );
                          if (!showAdAfter) return postWidget;
                          final adIndex = ((index + 1) ~/ adFrequency - 1) %
                              feedAds.length;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              postWidget,
                              NativeAdCard(ad: feedAds[adIndex]),
                            ],
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoriesHighlightsBar extends StatelessWidget {
  final List<WorkEntity> works;
  final Map<String, ChapterUpdateAlert> alertsByWorkKey;
  final List<Color> ringColors;
  final VoidCallback onCreatePost;
  final VoidCallback onOpenReels;
  final ValueChanged<ChapterUpdateAlert> onOpenChapterAlert;

  const _StoriesHighlightsBar({
    required this.works,
    this.alertsByWorkKey = const <String, ChapterUpdateAlert>{},
    required this.ringColors,
    required this.onCreatePost,
    required this.onOpenReels,
    required this.onOpenChapterAlert,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SizedBox(
      height: 98,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        itemCount: works.length + 2,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          if (index == 0) {
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onCreatePost,
              child: SizedBox(
                width: 64,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: ringColors),
                      ),
                      child: CircleAvatar(
                        radius: 24,
                        backgroundColor: cs.surfaceContainerHigh,
                        child: Icon(Icons.add, color: cs.primary),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Postar',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            );
          }

          if (index == 1) {
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onOpenReels,
              child: SizedBox(
                width: 64,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [ringColors.last, cs.tertiary],
                        ),
                      ),
                      child: CircleAvatar(
                        radius: 24,
                        backgroundColor: cs.surfaceContainerHigh,
                        child: Icon(
                          Icons.play_circle_outline_rounded,
                          color: cs.tertiary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Clipes',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          final work = works[index - 2];
          final alert = alertsByWorkKey[work.canonicalKey];
          final hasNewChapter = alert != null;
          final badgeText = alert == null
              ? null
              : 'Cap. ${alert.latestChapter.chapterNumberRaw}';

          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              if (alert != null) {
                onOpenChapterAlert(alert);
                return;
              }
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => WorkDetailScreen(work: work),
                ),
              );
            },
            child: SizedBox(
              width: 68,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.bottomCenter,
                    children: [
                      Container(
                        padding: EdgeInsets.all(hasNewChapter ? 3 : 2.2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: hasNewChapter
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    ringColors.first,
                                    ringColors.last,
                                    cs.tertiary,
                                  ],
                                )
                              : LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    ringColors.first.withValues(alpha: 0.65),
                                    ringColors.last.withValues(alpha: 0.65),
                                  ],
                                ),
                        ),
                        child: CircleAvatar(
                          radius: 24,
                          backgroundColor: cs.surfaceContainerHigh,
                          foregroundImage: work.coverUrl.isNotEmpty
                              ? ResizeImage.resizeIfNeeded(
                                  160,
                                  null,
                                  NetworkImage(work.coverUrl),
                                )
                              : null,
                          child: Icon(
                            Icons.auto_stories_outlined,
                            size: 20,
                            color: cs.primary,
                          ),
                        ),
                      ),
                      if (alert != null)
                        Positioned(
                          bottom: -4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: alert.isSeen ? cs.secondary : cs.primary,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: cs.surface,
                                width: 1.4,
                              ),
                            ),
                            child: Text(
                              badgeText!,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 9,
                                height: 1.1,
                                fontWeight: FontWeight.w800,
                                color: alert.isSeen
                                    ? cs.onSecondary
                                    : cs.onPrimary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    work.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: hasNewChapter
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

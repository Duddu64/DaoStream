import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/follow_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/post_bookmarks_controller.dart';
import '../controllers/profile_controller.dart';
import '../controllers/theme_controller.dart';
import '../controllers/user_profile_controller.dart';
import '../widgets/creator_clips_grid_tab.dart';
import '../widgets/edit_profile_sheet.dart';
import '../widgets/post_card.dart';
import '../widgets/qr_code_sheet.dart';
import '../widgets/reading_stats_card.dart';
import '../widgets/user_search_sheet.dart';
import '../widgets/work_card.dart';
import 'post_thread_screen.dart';
import 'settings_screen.dart';
import 'theme_factory_screen.dart';
import 'work_detail_screen.dart';

/// Tela de Perfil no formato editorial / Instagram:
/// avatar com anel gradiente, contadores (Obras / Seguindo / Biblioteca),
/// bio, ações rápidas (Editar perfil / Theme Factory) e abas de grade.
///
/// Configurações técnicas (chaves NOSTR, Bunker, Amber, Relays, NSFW, SQLite)
/// ficam centralizadas na [SettingsScreen] acessível pela engrenagem no topo.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
    );
  }

  void _openThemeFactory(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ThemeFactoryScreen()),
    );
  }

  Future<void> _openEditProfile(
    BuildContext context,
    UserProfileEntity? initialProfile,
  ) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => EditProfileSheet(initialProfile: initialProfile),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authAsync = ref.watch(authControllerProvider);
    final icons = ref.watch(daoIconsProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return authAsync.when(
      loading: () => Scaffold(
        appBar: AppBar(
          title: const Text('Perfil'),
          actions: [
            IconButton(
              tooltip: 'Theme Factory',
              icon: Icon(icons.themeFactory),
              onPressed: () => _openThemeFactory(context),
            ),
            IconButton(
              tooltip: 'Configurações',
              icon: Icon(icons.settings),
              onPressed: () => _openSettings(context),
            ),
          ],
        ),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(
          title: const Text('Perfil'),
          actions: [
            IconButton(
              tooltip: 'Theme Factory',
              icon: Icon(icons.themeFactory),
              onPressed: () => _openThemeFactory(context),
            ),
            IconButton(
              tooltip: 'Configurações',
              icon: Icon(icons.settings),
              onPressed: () => _openSettings(context),
            ),
          ],
        ),
        body: Center(child: Text('Erro de autenticação: $err')),
      ),
      data: (session) {
        if (!session.isAuthenticated || session.pubKeyHex == null) {
          return _SignedOutProfileView(
            onCreateAccount: () async {
              await ref.read(authControllerProvider.notifier).createAccount();
            },
            onOpenSettings: () => _openSettings(context),
            onOpenThemeFactory: () => _openThemeFactory(context),
          );
        }

        final pubKeyHex = session.pubKeyHex!.toLowerCase();
        final profile = ref.watch(profileByPubKeyProvider(pubKeyHex)).value;
        final followState = ref.watch(followControllerProvider);
        final libraryState = ref.watch(libraryControllerProvider);
        final entitlement = ref.watch(
          monetizationControllerProvider.select((s) => s.entitlement),
        );
        final isSupporter =
            entitlement.isPaid && entitlement.tier.hasSupporterBadge;
        final worksAsync = ref.watch(userWorksProvider(pubKeyHex));
        final works = worksAsync.value ?? const <WorkEntity>[];

        final uniqueSavedWorks = _collectUniqueSavedWorks(libraryState);

        final npub = session.npub ?? Nip19Helper.tryEncodeNpub(pubKeyHex) ?? pubKeyHex;
        final shortNpub = Nip19Helper.formatShortPubKey(pubKeyHex);
        final displayName =
            profile?.preferredName.isNotEmpty == true &&
                profile!.preferredName.toLowerCase() != pubKeyHex
            ? profile.preferredName
            : shortNpub;

        return DefaultTabController(
          length: 5,
          child: Scaffold(
            body: NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverAppBar(
                  pinned: true,
                  expandedHeight: 148,
                  automaticallyImplyLeading: false,
                  backgroundColor: cs.surface,
                  surfaceTintColor: Colors.transparent,
                  title: AnimatedOpacity(
                    opacity: innerBoxIsScrolled ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            displayName,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (profile?.nip05Verified == true) ...[
                          const SizedBox(width: 5),
                          Icon(Icons.verified, size: 17, color: cs.primary),
                        ],
                      ],
                    ),
                  ),
                  actions: [
                    _BannerIconButton(
                      tooltip: 'Meu QR Code',
                      icon: Icons.qr_code_2_rounded,
                      onPressed: () => showProfileQrSheet(
                        context,
                        ref,
                        pubKeyHex: pubKeyHex,
                        displayName: displayName,
                        pictureUrl: profile?.pictureUrl,
                        isOwnProfile: true,
                      ),
                    ),
                    const SizedBox(width: 6),
                    _BannerIconButton(
                      tooltip: 'Buscar usuários',
                      icon: Icons.person_search_outlined,
                      onPressed: () => showUserSearchSheet(context),
                    ),
                    const SizedBox(width: 6),
                    _BannerIconButton(
                      tooltip: 'Theme Factory',
                      icon: icons.themeFactory,
                      onPressed: () => _openThemeFactory(context),
                    ),
                    const SizedBox(width: 6),
                    _BannerIconButton(
                      tooltip: 'Configurações',
                      icon: icons.settings,
                      onPressed: () => _openSettings(context),
                    ),
                    const SizedBox(width: 10),
                  ],
                  flexibleSpace: FlexibleSpaceBar(
                    collapseMode: CollapseMode.parallax,
                    background: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (profile?.bannerUrl != null &&
                            profile!.bannerUrl!.isNotEmpty)
                          Image.network(
                            profile.bannerUrl!,
                            fit: BoxFit.cover,
                            cacheWidth: 1080,
                            errorBuilder: (_, _, _) =>
                                _ProfileBannerPlaceholder(cs: cs),
                          )
                        else
                          _ProfileBannerPlaceholder(cs: cs),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.45, 1.0],
                              colors: [
                                Colors.black.withValues(alpha: 0.32),
                                Colors.transparent,
                                cs.surface.withValues(alpha: 0.65),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            GestureDetector(
                              onTap: () => _openEditProfile(context, profile),
                              child: _GradientAvatarRing(
                                radius: 36,
                                primary: cs.primary,
                                secondary: cs.secondary,
                                imageUrl: profile?.pictureUrl,
                                fallbackLetter: displayName.isNotEmpty
                                    ? displayName.characters.first.toUpperCase()
                                    : 'D',
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        displayName,
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      if (profile?.nip05Verified == true)
                                        Icon(
                                          Icons.verified,
                                          size: 18,
                                          color: cs.primary,
                                        ),
                                      if (isSupporter)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                cs.primary,
                                                cs.secondary,
                                              ],
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.workspace_premium_rounded,
                                                size: 13,
                                                color: Colors.white,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Apoiador ${entitlement.tier.name.toUpperCase()}',
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (profile?.nip05 != null &&
                                          profile!.nip05!.trim().isNotEmpty)
                                        Text(
                                          profile.nip05!.trim(),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: cs.secondary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () {
                                          Clipboard.setData(
                                            ClipboardData(text: npub),
                                          );
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text('npub copiado!'),
                                            ),
                                          );
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: cs.surfaceContainerHighest
                                                .withValues(alpha: 0.65),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            border: Border.all(
                                              color: cs.outlineVariant
                                                  .withValues(alpha: 0.4),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                shortNpub,
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      fontFamily: 'monospace',
                                                      color:
                                                          cs.onSurfaceVariant,
                                                    ),
                                              ),
                                              const SizedBox(width: 5),
                                              Icon(
                                                Icons.copy,
                                                size: 12,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (profile?.about != null &&
                            profile!.about!.trim().isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            profile.about!.trim(),
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                        if (profile?.lud16 != null &&
                            profile!.lud16!.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(Icons.bolt, size: 15, color: cs.primary),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  profile.lud16!.trim(),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () =>
                                    _openEditProfile(context, profile),
                                icon: const Icon(Icons.edit_outlined, size: 17),
                                label: const Text(
                                  'Editar perfil',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _openThemeFactory(context),
                                icon: Icon(icons.themeFactory, size: 17),
                                label: const Text(
                                  'Theme Factory',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _StatCounter(
                                count: followState.followedPubKeys.length,
                                label: 'Seguindo',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _StatCounter(
                                count: uniqueSavedWorks.length,
                                label: 'Biblioteca',
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _StatCounter(
                                count: works.length,
                                label: 'Obras',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const ReadingStatsCard(),
                      ],
                    ),
                  ),
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _TabBarSliverDelegate(
                    TabBar(
                      indicatorColor: cs.primary,
                      labelColor: cs.primary,
                      unselectedLabelColor: cs.onSurfaceVariant,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                      tabs: [
                        const Tab(
                          icon: Icon(Icons.grid_on_rounded),
                          text: 'Obras',
                        ),
                        const Tab(
                          icon: Icon(Icons.play_circle_outline_rounded),
                          text: 'Clipes',
                        ),
                        const Tab(
                          icon: Icon(Icons.dynamic_feed_outlined),
                          text: 'Posts',
                        ),
                        const Tab(
                          icon: Icon(Icons.photo_library_outlined),
                          text: 'Mídia',
                        ),
                        Tab(
                          icon: Icon(icons.library),
                          text: 'Salvos',
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              body: TabBarView(
                children: [
                  _WorksGridTab(
                    works: works,
                    emptyIcon: Icons.auto_stories_outlined,
                    emptyTitle: 'Nenhuma obra publicada ainda',
                    emptySubtitle:
                        'Toque no botão + na barra inferior para publicar seu mangá ou manhwa.',
                  ),
                  CreatorClipsGridTab(
                    pubKeyHex: pubKeyHex,
                    isOwnProfile: true,
                  ),
                  _UserPostsTab(pubKeyHex: pubKeyHex),
                  _UserMediaGridTab(pubKeyHex: pubKeyHex),
                  _SavedTab(
                    savedWorks: uniqueSavedWorks,
                    emptyIcon: icons.library,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  List<WorkEntity> _collectUniqueSavedWorks(LibraryState libraryState) {
    final byCoord = <String, WorkEntity>{};
    for (final list in libraryState.worksByCategory.values) {
      for (final w in list) {
        byCoord[w.coordinate.toTagValue()] = w;
      }
    }
    return byCoord.values.toList(growable: false);
  }
}

class _SignedOutProfileView extends ConsumerWidget {
  final Future<void> Function() onCreateAccount;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenThemeFactory;

  const _SignedOutProfileView({
    required this.onCreateAccount,
    required this.onOpenSettings,
    required this.onOpenThemeFactory,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final icons = ref.watch(daoIconsProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final libraryState = ref.watch(libraryControllerProvider);
    final savedCount = libraryState.worksByCategory.values
        .expand((l) => l)
        .map((w) => w.coordinate.toTagValue())
        .toSet()
        .length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Perfil'),
        actions: [
          IconButton(
            tooltip: 'Theme Factory',
            icon: Icon(icons.themeFactory),
            onPressed: onOpenThemeFactory,
          ),
          IconButton(
            tooltip: 'Configurações',
            icon: Icon(icons.settings),
            onPressed: onOpenSettings,
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [cs.primary, cs.secondary],
                        ),
                      ),
                      child: CircleAvatar(
                        radius: 38,
                        backgroundColor: cs.surface,
                        child: ClipOval(
                          child: Image.asset(
                            'assets/branding/daostream_logo.png',
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Icon(
                              icons.profile,
                              size: 36,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Conecte sua identidade NOSTR',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Crie um perfil descentralizado para publicar obras, comentar, seguir criadores e sincronizar sua biblioteca ($savedCount salvas localmente).',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: onCreateAccount,
                        icon: const Icon(Icons.key_rounded),
                        label: const Text('Criar nova identidade NOSTR'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: onOpenSettings,
                        icon: Icon(icons.settings),
                        label: const Text('Entrar com nsec / Bunker / Amber'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: onOpenThemeFactory,
                        icon: Icon(icons.themeFactory),
                        label: const Text('Explorar Theme Factory'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GradientAvatarRing extends StatelessWidget {
  final double radius;
  final Color primary;
  final Color secondary;
  final String? imageUrl;
  final String fallbackLetter;

  const _GradientAvatarRing({
    required this.radius,
    required this.primary,
    required this.secondary,
    required this.imageUrl,
    required this.fallbackLetter,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(2.8),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [primary, secondary],
        ),
      ),
      child: CircleAvatar(
        radius: radius,
        backgroundColor: theme.colorScheme.surface,
        child: CircleAvatar(
          radius: radius - 2,
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundImage:
              imageUrl != null && imageUrl!.isNotEmpty
              ? ResizeImage.resizeIfNeeded(256, null, NetworkImage(imageUrl!))
              : null,
          child: Text(
            fallbackLetter,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileBannerPlaceholder extends StatelessWidget {
  final ColorScheme cs;

  const _ProfileBannerPlaceholder({required this.cs});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primaryContainer.withValues(alpha: 0.75),
            cs.secondaryContainer.withValues(alpha: 0.65),
          ],
        ),
      ),
    );
  }
}

class _BannerIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  const _BannerIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, color: Colors.white, size: 20),
        onPressed: onPressed,
      ),
    );
  }
}

class _StatCounter extends StatelessWidget {
  final int count;
  final String label;

  const _StatCounter({required this.count, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$count',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _WorksGridTab extends StatelessWidget {
  final List<WorkEntity> works;
  final IconData emptyIcon;
  final String emptyTitle;
  final String emptySubtitle;

  const _WorksGridTab({
    required this.works,
    required this.emptyIcon,
    required this.emptyTitle,
    required this.emptySubtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (works.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(emptyIcon, size: 42, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 10),
              Text(
                emptyTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                emptySubtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 900
            ? 5
            : constraints.maxWidth >= 600
            ? 4
            : 3;
        return GridView.builder(
          padding: const EdgeInsets.all(6),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 6,
            mainAxisSpacing: 6,
            childAspectRatio: 0.68,
          ),
          itemCount: works.length,
          itemBuilder: (context, index) {
            final work = works[index];
            return WorkCard(
              work: work,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => WorkDetailScreen(work: work),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _UserPostsTab extends ConsumerWidget {
  final String pubKeyHex;

  const _UserPostsTab({required this.pubKeyHex});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final postsAsync = ref.watch(userPostsProvider(pubKeyHex));
    final theme = Theme.of(context);

    return postsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Erro ao carregar posts: $err')),
      data: (posts) {
        if (posts.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.dynamic_feed_outlined,
                    size: 42,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Nenhum post publicado ainda',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: posts.length,
          itemBuilder: (context, index) => PostCard(post: posts[index]),
        );
      },
    );
  }
}

class _TabBarSliverDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;

  const _TabBarSliverDelegate(this.tabBar);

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
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface.withValues(alpha: 0.92),
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _TabBarSliverDelegate oldDelegate) =>
      tabBar != oldDelegate.tabBar;
}

class _UserMediaGridTab extends ConsumerWidget {
  final String pubKeyHex;

  const _UserMediaGridTab({required this.pubKeyHex});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final postsAsync = ref.watch(userPostsProvider(pubKeyHex));
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return postsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Erro ao carregar mídias: $err')),
      data: (posts) {
        final mediaItems = [
          for (final p in posts)
            for (final img in p.imageMedia) (post: p, asset: img),
        ];

        if (mediaItems.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.photo_library_outlined,
                    size: 42,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Nenhuma mídia publicada ainda',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Publique posts com fotos para preencher sua grade de mídia.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.all(4),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
          ),
          itemCount: mediaItems.length,
          itemBuilder: (context, index) {
            final entry = mediaItems[index];
            return InkWell(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PostThreadScreen(rootPost: entry.post),
                  ),
                );
              },
              child: Image.network(
                entry.asset.url,
                fit: BoxFit.cover,
                cacheWidth: 420,
                errorBuilder: (_, _, _) => Container(
                  color: cs.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _SavedTab extends ConsumerWidget {
  final List<WorkEntity> savedWorks;
  final IconData emptyIcon;

  const _SavedTab({required this.savedWorks, required this.emptyIcon});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks = ref.watch(postBookmarksProvider);
    final savedPosts = bookmarks.sortedPosts;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    if (savedPosts.isEmpty && savedWorks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(emptyIcon, size: 42, color: cs.onSurfaceVariant),
              const SizedBox(height: 10),
              Text(
                'Nenhum item salvo ainda',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Salve posts (Bookmarks NIP-51) ou adicione obras à biblioteca para vê-los aqui.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (savedPosts.isNotEmpty) ...[
          Text(
            'Posts salvos (${savedPosts.length})',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          for (final post in savedPosts)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PostCard(post: post),
            ),
        ],
        if (savedWorks.isNotEmpty) ...[
          if (savedPosts.isNotEmpty) const SizedBox(height: 12),
          Text(
            'Obras salvas (${savedWorks.length})',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.62,
            ),
            itemCount: savedWorks.length,
            itemBuilder: (context, index) {
              final work = savedWorks[index];
              return WorkCard(
                work: work,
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
        ],
      ],
    );
  }
}

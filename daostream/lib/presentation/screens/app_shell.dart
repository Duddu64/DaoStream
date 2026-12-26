import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/deep_link_service.dart';
import '../../domain/entities/legal_policy.dart';
import '../../l10n/l10n.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/theme_controller.dart';
import '../controllers/update_controller.dart';
import '../routing/deep_link_navigator.dart';
import '../widgets/offline_status_banner.dart';
import '../widgets/post_composer_sheet.dart';
import '../widgets/skeleton_loader.dart';
import '../widgets/update_dialog.dart';
import 'catalog_screen.dart';
import 'feed_screen.dart';
import 'legal_documents_screen.dart';
import 'library_screen.dart';
import 'profile_screen.dart';
import 'publish_video_screen.dart';
import 'publish_work_screen.dart';
import 'theme_factory_screen.dart';

/// Shell principal com wireframe estilo **Instagram**:
/// - 5 posições: **Feed**, **Explorar**, **Criar (+ central)**, **Biblioteca**, **Perfil**;
/// - Mobile (`< 768px`): `NavigationBar` inferior limpa;
/// - Tablet/Desktop/Web (`>= 768px`): `NavigationRail` lateral com marca DaoStream;
/// - Ícones dinâmicos controlados pelo `DaoIconPack` do **Theme Factory**.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  // Índice da tela no IndexedStack: 0=Feed, 1=Explorar, 2=Biblioteca, 3=Perfil
  int _screenIndex = 0;
  // Montagem preguiçosa: só instancia abas secundárias na 1ª visita (alivia o boot).
  final Set<int> _mountedScreens = <int>{0};
  StreamSubscription<String>? _deepLinkSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref
            .read(appUpdateControllerProvider.notifier)
            .checkOnStartupIfEnabled(),
      );
      unawaited(_initDeepLinks());
    });
  }

  Future<void> _initDeepLinks() async {
    final service = ref.read(deepLinkServiceProvider);
    _deepLinkSub = service.links.listen((raw) {
      if (!mounted) return;
      unawaited(handleDaoStreamDeepLink(context, ref, raw));
    });
    final initial = await service.getInitialLink();
    if (initial != null && mounted) {
      await handleDaoStreamDeepLink(context, ref, initial);
    }
  }

  @override
  void dispose() {
    unawaited(_deepLinkSub?.cancel());
    super.dispose();
  }

  static const _screens = <Widget>[
    FeedScreen(),
    CatalogScreen(),
    LibraryScreen(),
    ProfileScreen(),
  ];

  int get _navIndex => _screenIndex < 2 ? _screenIndex : _screenIndex + 1;

  void _onDestinationSelected(int navIndex) {
    if (navIndex == 2) {
      _openCreateMenu();
      return;
    }
    final mappedScreen = navIndex < 2 ? navIndex : navIndex - 1;
    setState(() {
      _mountedScreens.add(mappedScreen);
      _screenIndex = mappedScreen;
    });
  }

  List<Widget> _buildLazyScreens() => List<Widget>.generate(
    _screens.length,
    (i) => _mountedScreens.contains(i) ? _screens[i] : const SizedBox.shrink(),
    growable: false,
  );

  Future<void> _openCreateMenu() async {
    final theme = Theme.of(context);
    final icons = ref.read(daoIconsProvider);
    final l10n = context.l10n;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.createSheetTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(
                    Icons.edit_outlined,
                    color: theme.colorScheme.primary,
                  ),
                ),
                title: Text(l10n.createPostTitle),
                subtitle: Text(l10n.createPostSubtitle),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    showDragHandle: true,
                    builder: (_) => const PostComposerSheet(),
                  );
                },
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: theme.colorScheme.tertiaryContainer,
                  child: Icon(
                    Icons.video_call_outlined,
                    color: theme.colorScheme.tertiary,
                  ),
                ),
                title: Text(l10n.createVideoTitle),
                subtitle: Text(l10n.createVideoSubtitle),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PublishVideoScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  child: Icon(
                    Icons.auto_stories_outlined,
                    color: theme.colorScheme.secondary,
                  ),
                ),
                title: Text(l10n.createWorkTitle),
                subtitle: Text(l10n.createWorkSubtitle),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PublishWorkScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: theme.colorScheme.primary.withValues(
                    alpha: 0.18,
                  ),
                  child: Icon(
                    icons.themeFactory,
                    color: theme.colorScheme.primary,
                  ),
                ),
                title: Text(l10n.createThemeTitle),
                subtitle: Text(l10n.createThemeSubtitle),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ThemeFactoryScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 768;
    final icons = ref.watch(daoIconsProvider);
    final themeConfig = ref.watch(daoThemeConfigProvider);

    final createBadge = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(
          colors: [themeConfig.primaryColor, themeConfig.secondaryColor],
        ),
      ),
      child: Icon(
        icons.create,
        size: 20,
        color:
            ThemeData.estimateBrightnessForColor(themeConfig.primaryColor) ==
                Brightness.dark
            ? Colors.white
            : Colors.black,
      ),
    );

    final l10n = context.l10n;
    final destinations = <NavigationDestination>[
      NavigationDestination(
        icon: Icon(icons.home),
        selectedIcon: Icon(icons.homeSelected),
        label: l10n.navFeed,
      ),
      NavigationDestination(
        icon: Icon(icons.explore),
        selectedIcon: Icon(icons.exploreSelected),
        label: l10n.navExplore,
      ),
      NavigationDestination(
        icon: createBadge,
        selectedIcon: createBadge,
        label: l10n.navCreate,
      ),
      NavigationDestination(
        icon: Icon(icons.library),
        selectedIcon: Icon(icons.librarySelected),
        label: l10n.navLibrary,
      ),
      NavigationDestination(
        icon: Icon(icons.profile),
        selectedIcon: Icon(icons.profileSelected),
        label: l10n.navProfile,
      ),
    ];

    if (isWide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              leading: const Padding(
                padding: EdgeInsets.only(top: 12, bottom: 16),
                child: DaoStreamBrandMark(size: 34),
              ),
              selectedIndex: _navIndex,
              onDestinationSelected: _onDestinationSelected,
              labelType: NavigationRailLabelType.all,
              destinations: destinations
                  .map(
                    (d) => NavigationRailDestination(
                      icon: d.icon,
                      selectedIcon: d.selectedIcon,
                      label: Text(d.label),
                    ),
                  )
                  .toList(growable: false),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  const UpdateAvailableBanner(),
                  const OfflineStatusBanner(),
                  const _LegalConsentBanner(),
                  Expanded(
                    child: IndexedStack(
                      index: _screenIndex,
                      children: _buildLazyScreens(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: Column(
        children: [
          const UpdateAvailableBanner(),
          const OfflineStatusBanner(),
          const _LegalConsentBanner(),
          Expanded(
            child: IndexedStack(
              index: _screenIndex,
              children: _buildLazyScreens(),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 66,
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        selectedIndex: _navIndex,
        onDestinationSelected: _onDestinationSelected,
        destinations: destinations,
      ),
    );
  }
}

class _LegalConsentBanner extends ConsumerWidget {
  const _LegalConsentBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider);
    final isHydrated = ref.read(appPreferencesProvider.notifier).isHydrated;
    if (!isHydrated || prefs.hasAcceptedCurrentLegal) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: cs.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(
                Icons.gavel_outlined,
                size: 18,
                color: cs.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Revise nossos Termos de Uso, Privacidade (LGPD) e Diretrizes (v${LegalPolicies.currentVersion}).',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSecondaryContainer,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const LegalDocumentsScreen(),
                    ),
                  );
                },
                child: const Text('Ler'),
              ),
              FilledButton.tonal(
                onPressed: () => ref
                    .read(appPreferencesProvider.notifier)
                    .acceptLegalPolicies(),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Aceitar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

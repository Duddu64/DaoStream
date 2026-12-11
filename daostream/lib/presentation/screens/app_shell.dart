import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/theme_controller.dart';
import '../controllers/update_controller.dart';
import '../widgets/post_composer_sheet.dart';
import '../widgets/skeleton_loader.dart';
import '../widgets/update_dialog.dart';
import 'catalog_screen.dart';
import 'feed_screen.dart';
import 'library_screen.dart';
import 'profile_screen.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref
              .read(appUpdateControllerProvider.notifier)
              .checkOnStartupIfEnabled(),
        );
      }
    });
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
    setState(() => _screenIndex = mappedScreen);
  }

  Future<void> _openCreateMenu() async {
    final theme = Theme.of(context);
    final icons = ref.read(daoIconsProvider);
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
                'Criar no DaoStream',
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
                title: const Text('Novo post no Feed'),
                subtitle: const Text(
                  'Publique recomendações, teorias ou vincule uma obra (kind: 1)',
                ),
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
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  child: Icon(
                    Icons.auto_stories_outlined,
                    color: theme.colorScheme.secondary,
                  ),
                ),
                title: const Text('Publicar nova obra'),
                subtitle: const Text(
                  'Cadastre mangá, manhwa, manhua ou webtoon (kind: 35001)',
                ),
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
                title: const Text('Theme Factory'),
                subtitle: const Text(
                  'Personalize cores, ícones e plano de fundo do app',
                ),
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

    final destinations = <NavigationDestination>[
      NavigationDestination(
        icon: Icon(icons.home),
        selectedIcon: Icon(icons.homeSelected),
        label: 'Feed',
      ),
      NavigationDestination(
        icon: Icon(icons.explore),
        selectedIcon: Icon(icons.exploreSelected),
        label: 'Explorar',
      ),
      NavigationDestination(
        icon: createBadge,
        selectedIcon: createBadge,
        label: 'Criar',
      ),
      NavigationDestination(
        icon: Icon(icons.library),
        selectedIcon: Icon(icons.librarySelected),
        label: 'Biblioteca',
      ),
      NavigationDestination(
        icon: Icon(icons.profile),
        selectedIcon: Icon(icons.profileSelected),
        label: 'Perfil',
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
                  Expanded(
                    child: IndexedStack(
                      index: _screenIndex,
                      children: _screens,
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
          Expanded(
            child: IndexedStack(index: _screenIndex, children: _screens),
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

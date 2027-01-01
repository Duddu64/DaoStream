import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/services/local_file_reader.dart';
import '../../domain/entities/community_theme.dart';
import '../controllers/auth_controller.dart';
import '../controllers/interaction_controller.dart';
import '../controllers/profile_controller.dart';
import '../controllers/theme_controller.dart';
import '../controllers/theme_store_controller.dart';
import '../screens/user_profile_screen.dart';
import '../theme/app_theme.dart';
import '../theme/theme_factory.dart';
import 'zap_dialog.dart';

/// Abre o modal para publicar o tema atualmente configurado no Estúdio na
/// Loja Comunitária NOSTR (`kind: 35004`).
Future<void> showPublishThemeSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _PublishThemeSheet(),
  );
}

/// Aba **Loja Comunidade** dentro da `ThemeFactoryScreen`:
/// lista temas publicados por criadores na rede NOSTR (`kind: 35004`),
/// com filtros, pré-visualização visual, aplicação em 1 toque, curtida NIP-25
/// e Zap NIP-57 para apoiar o autor do tema.
class CommunityThemeStoreTab extends ConsumerStatefulWidget {
  const CommunityThemeStoreTab({super.key});

  @override
  ConsumerState<CommunityThemeStoreTab> createState() =>
      _CommunityThemeStoreTabState();
}

class _CommunityThemeStoreTabState
    extends ConsumerState<CommunityThemeStoreTab> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(themeStoreFilterProvider);
    final themesAsync = ref.watch(filteredCommunityThemesProvider);
    final activeConfig = ref.watch(daoThemeConfigProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: 'Buscar temas da comunidade (ex.: anime, neon)...',
                        isDense: true,
                        suffixIcon: filter.query.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  ref
                                      .read(themeStoreFilterProvider.notifier)
                                      .setQuery('');
                                },
                              )
                            : null,
                      ),
                      onChanged: (v) => ref
                          .read(themeStoreFilterProvider.notifier)
                          .setQuery(v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Atualizar loja',
                    onPressed: () =>
                        ref.read(communityThemesProvider.notifier).refresh(),
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  FilterChip(
                    avatar: Icon(
                      Icons.verified_rounded,
                      size: 15,
                      color: cs.primary,
                    ),
                    label: const Text('Curados'),
                    selected: filter.curatedOnly,
                    onSelected: (v) => ref
                        .read(themeStoreFilterProvider.notifier)
                        .setCuratedOnly(v),
                  ),
                  const SizedBox(width: 6),
                  FilterChip(
                    label: const Text('Com Wallpaper'),
                    selected: filter.withWallpaperOnly,
                    onSelected: (v) => ref
                        .read(themeStoreFilterProvider.notifier)
                        .setWithWallpaperOnly(v),
                  ),
                  const SizedBox(width: 6),
                  for (final mode in const [
                    AppThemeMode.dark,
                    AppThemeMode.amoled,
                    AppThemeMode.light,
                  ]) ...[
                    ChoiceChip(
                      label: Text(mode.label),
                      selected: filter.mode == mode,
                      onSelected: (selected) => ref
                          .read(themeStoreFilterProvider.notifier)
                          .setMode(selected ? mode : null),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              child: Card(
                color: cs.primaryContainer.withValues(alpha: 0.35),
                child: ListTile(
                  leading: Icon(Icons.publish_rounded, color: cs.primary),
                  title: const Text(
                    'Compartilhe seu tema na rede NOSTR',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Publique suas cores, ícones e wallpaper (kind: 35004) para toda a comunidade.',
                  ),
                  trailing: FilledButton(
                    onPressed: () => showPublishThemeSheet(context),
                    child: const Text('Publicar'),
                  ),
                ),
              ),
            ),
            Expanded(
              child: themesAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Erro ao carregar temas da comunidade: $err'),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: () => ref
                              .read(communityThemesProvider.notifier)
                              .refresh(),
                          child: const Text('Tentar novamente'),
                        ),
                      ],
                    ),
                  ),
                ),
                data: (themes) {
                  if (themes.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.storefront_outlined,
                              size: 48,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              filter.hasActiveFilters
                                  ? 'Nenhum tema encontrado com esses filtros'
                                  : 'Nenhum tema comunitário encontrado ainda',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Seja o primeiro a publicar seu tema personalizado na rede NOSTR!',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: () => showPublishThemeSheet(context),
                              icon: const Icon(Icons.publish_rounded),
                              label: const Text('Publicar meu tema'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                    itemCount: themes.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final item = themes[index];
                      final isApplied =
                          activeConfig.presetId == item.config.presetId;
                      return _CommunityThemeCard(
                        themeEntity: item,
                        isApplied: isApplied,
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommunityThemeCard extends ConsumerStatefulWidget {
  final CommunityThemeEntity themeEntity;
  final bool isApplied;

  const _CommunityThemeCard({
    required this.themeEntity,
    required this.isApplied,
  });

  @override
  ConsumerState<_CommunityThemeCard> createState() =>
      _CommunityThemeCardState();
}

class _CommunityThemeCardState extends ConsumerState<_CommunityThemeCard> {
  bool _liked = false;

  Future<void> _applyTheme() async {
    await ref
        .read(daoThemeConfigProvider.notifier)
        .setConfig(widget.themeEntity.config);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Tema "${widget.themeEntity.name}" aplicado!'),
      ),
    );
  }

  Future<void> _likeTheme() async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR para curtir temas.'),
        ),
      );
      return;
    }
    setState(() => _liked = true);
    try {
      await ref.read(interactionRepositoryProvider).publishReaction(
        targetEventId: widget.themeEntity.eventId,
        targetPubKey: widget.themeEntity.authorPubKey,
        targetCoordinate: widget.themeEntity.coordinate,
        targetKind: NostrKinds.daoStreamTheme,
        reactionContent: '+',
        signer: session.signer!,
      );
    } catch (_) {
      if (mounted) setState(() => _liked = false);
    }
  }

  Future<void> _deleteOwnTheme() async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted || !session.isAuthenticated) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remover tema da loja (NIP-09)?'),
        content: Text(
          'Um evento de exclusão (kind: 5) será enviado aos relays para "${widget.themeEntity.name}".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await ref.read(libraryRepositoryProvider).publishDeletion(
        signer: session.signer!,
        eventIds: [widget.themeEntity.eventId],
        coordinates: [widget.themeEntity.coordinate],
        kinds: const [NostrKinds.daoStreamTheme],
        reason: 'Theme deleted by author',
      );
      ref
          .read(deletedEventIdsProvider.notifier)
          .markDeleted(widget.themeEntity.eventId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tema removido da loja (NIP-09).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao remover tema: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.themeEntity;
    final cfg = item.config;
    final icons = cfg.icons;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final profile = ref.watch(profileByPubKeyProvider(item.authorPubKey)).value;
    final auth = ref.watch(authControllerProvider).value;
    final isOwn =
        auth?.pubKeyHex?.toLowerCase() == item.authorPubKey.toLowerCase();
    final isCurated = DaoStreamCurators.isOfficialCurator(item.authorPubKey);
    final authorName =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName.toLowerCase() != item.authorPubKey
        ? profile.preferredName
        : Nip19Helper.formatShortPubKey(item.authorPubKey);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: widget.isApplied ? cs.primary : cs.outlineVariant,
          width: widget.isApplied ? 1.8 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Prévia visual do tema (wallpaper/gradiente + paleta + pacote de ícones)
          SizedBox(
            height: 92,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _CommunityThemePreviewBg(config: cfg),
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.15),
                          Colors.black.withValues(alpha: 0.72),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // Swatch duplo Primária + Secundária
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [cfg.primaryColor, cfg.secondaryColor],
                          ),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Icon(
                          icons.themeFactory,
                          size: 20,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '${cfg.mode.label} • ${cfg.iconPack.label}'
                              '${cfg.hasWallpaper ? ' • Wallpaper' : ''}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icons.home, size: 15, color: cfg.primaryColor),
                            const SizedBox(width: 6),
                            Icon(icons.explore, size: 15, color: Colors.white70),
                            const SizedBox(width: 6),
                            Icon(
                              icons.likeFilled,
                              size: 15,
                              color: cfg.secondaryColor,
                            ),
                            const SizedBox(width: 6),
                            Icon(icons.library, size: 15, color: Colors.white70),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                UserProfileScreen(pubKeyHex: item.authorPubKey),
                          ),
                        );
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.person_outline,
                            size: 15,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            authorName,
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (isCurated || profile?.nip05Verified == true) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.verified_rounded,
                              size: 14,
                              color: cs.primary,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (item.tags.isNotEmpty)
                      Text(
                        item.tags.take(3).map((t) => '#$t').join(' '),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.secondary,
                        ),
                      ),
                  ],
                ),
                if (item.description.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    item.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: _applyTheme,
                      icon: Icon(
                        widget.isApplied
                            ? Icons.check_circle
                            : Icons.download_done_rounded,
                        size: 17,
                      ),
                      label: Text(widget.isApplied ? 'Aplicado' : 'Aplicar tema'),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Curtir tema (NIP-25)',
                      onPressed: _likeTheme,
                      icon: Icon(
                        _liked ? icons.likeFilled : icons.like,
                        size: 20,
                        color: _liked ? cs.primary : cs.onSurfaceVariant,
                      ),
                    ),
                    if (profile?.lud16 != null &&
                        profile!.lud16!.trim().isNotEmpty)
                      IconButton(
                        tooltip: 'Enviar Zap ao criador',
                        onPressed: () {
                          showDialog<void>(
                            context: context,
                            builder: (_) => ZapDialog(
                              recipientPubKey: item.authorPubKey,
                              recipientName: authorName,
                              lud16: profile.lud16!,
                              targetEventId: item.eventId,
                            ),
                          );
                        },
                        icon: Icon(icons.zap, size: 20, color: cs.secondary),
                      ),
                    if (isOwn) ...[
                      const Spacer(),
                      IconButton(
                        tooltip: 'Remover da loja (NIP-09)',
                        onPressed: _deleteOwnTheme,
                        icon: Icon(
                          Icons.delete_outline,
                          size: 20,
                          color: cs.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommunityThemePreviewBg extends StatelessWidget {
  final DaoThemeConfig config;

  const _CommunityThemePreviewBg({required this.config});

  @override
  Widget build(BuildContext context) {
    if (config.wallpaperType == WallpaperSourceType.asset &&
        config.wallpaperValue != null) {
      return Image.asset(
        config.wallpaperValue!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _gradientFallback(),
      );
    }
    if (config.wallpaperType == WallpaperSourceType.network &&
        config.wallpaperValue != null) {
      return Image.network(
        config.wallpaperValue!,
        fit: BoxFit.cover,
        cacheWidth: 480,
        errorBuilder: (_, _, _) => _gradientFallback(),
      );
    }
    if (config.wallpaperType == WallpaperSourceType.gradient) {
      final preset = DaoWallpaperGradients.byId(config.wallpaperValue);
      if (preset != null) {
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: preset.colors,
            ),
          ),
        );
      }
    }
    return _gradientFallback();
  }

  Widget _gradientFallback() {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            config.primaryColor.withValues(alpha: 0.72),
            config.secondaryColor.withValues(alpha: 0.65),
            const Color(0xFF0F1115),
          ],
        ),
      ),
    );
  }
}

class _PublishThemeSheet extends ConsumerStatefulWidget {
  const _PublishThemeSheet();

  @override
  ConsumerState<_PublishThemeSheet> createState() => _PublishThemeSheetState();
}

class _PublishThemeSheetState extends ConsumerState<_PublishThemeSheet> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  final _tagsController = TextEditingController();
  bool _publishing = false;
  String? _statusNote;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final name = _nameController.text.trim();
    if (name.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dê um nome para o tema (mín. 2 letras).')),
      );
      return;
    }

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com sua identidade NOSTR na aba Perfil para publicar na loja.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _publishing = true;
      _statusNote = null;
    });

    try {
      var configToPublish = ref.read(daoThemeConfigProvider);

      // Se o usuário escolheu imagem da galeria local, faz upload automático no Blossom
      // para que toda a comunidade receba o wallpaper via URL https:// pública!
      if (configToPublish.wallpaperType == WallpaperSourceType.file &&
          configToPublish.wallpaperValue != null) {
        setState(() => _statusNote = 'Enviando wallpaper ao Blossom...');
        final payload = await readLocalImageFile(
          configToPublish.wallpaperValue!,
        );
        final appConfig = ref.read(appConfigProvider);
        final uploaded = await ref.read(blossomClientProvider).uploadMedia(
          bytes: payload.bytes,
          mimeType: payload.mimeType,
          serverUrls: appConfig.blossomServers,
          signer: session.signer!,
          mirrorToAllServers: false,
        );
        configToPublish = configToPublish.copyWith(
          wallpaperType: WallpaperSourceType.network,
          wallpaperValue: uploaded.url,
        );
      }

      setState(() => _statusNote = 'Assinando e publicando evento kind: 35004...');
      final tags = _tagsController.text
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toList(growable: false);

      final published = await ref.read(themeStoreRepositoryProvider).publishTheme(
        signer: session.signer!,
        slug: name,
        name: name,
        description: _descController.text.trim(),
        config: configToPublish,
        tags: tags,
      );

      ref.read(communityThemesProvider.notifier).registerLocalTheme(published);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Tema "$name" publicado na Loja NOSTR (kind: 35004)!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar tema: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _publishing = false;
          _statusNote = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(daoThemeConfigProvider);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final theme = Theme.of(context);

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Publicar tema na Loja NOSTR',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Seu tema atual (${config.mode.label} • ${config.iconPack.label}) será assinado como evento kind: 35004.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (config.wallpaperType == WallpaperSourceType.file) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.cloud_upload_outlined, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Seu wallpaper da galeria será enviado automaticamente ao Blossom para outros usuários verem.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Nome do tema *',
                hintText: 'Ex.: Neon Murim, Eclipse Violet...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _descController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Descrição (opcional)',
                hintText: 'Conte a inspiração do seu tema...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tagsController,
              decoration: const InputDecoration(
                labelText: 'Tags separadas por vírgula',
                hintText: 'anime, neon, minimal',
              ),
            ),
            if (_statusNote != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_statusNote!, style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _publishing ? null : _publish,
                icon: const Icon(Icons.publish_rounded),
                label: Text(_publishing ? 'Publicando...' : 'Publicar na Loja NOSTR'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/services/device_hardware_service.dart';
import '../../domain/entities/interaction.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/interaction_controller.dart';
import '../controllers/post_bookmarks_controller.dart';
import '../controllers/profile_controller.dart';
import '../controllers/theme_controller.dart';
import '../screens/post_thread_screen.dart';
import '../screens/user_profile_screen.dart';
import '../screens/work_detail_screen.dart';
import 'double_tap_heart_overlay.dart';
import 'poll_and_quote_widgets.dart';
import 'post_composer_sheet.dart';
import 'spoiler_shield.dart';
import 'video_player_card.dart';
import 'zap_dialog.dart';

class PostCard extends ConsumerStatefulWidget {
  final PostEntity post;
  final VoidCallback? onReport;
  final VoidCallback? onMuteAuthor;
  final VoidCallback? onReplyTap;
  final VoidCallback? onDeleted;
  final ValueChanged<String>? onHashtagTap;
  final bool enableProfileNavigation;
  final bool enableThreadNavigation;
  final bool fullContent;

  const PostCard({
    super.key,
    required this.post,
    this.onReport,
    this.onMuteAuthor,
    this.onReplyTap,
    this.onDeleted,
    this.onHashtagTap,
    this.enableProfileNavigation = true,
    this.enableThreadNavigation = true,
    this.fullContent = false,
  });

  @override
  ConsumerState<PostCard> createState() => _PostCardState();
}

class _PostCardState extends ConsumerState<PostCard> {
  bool _liked = false;
  bool _reposted = false;
  bool _busyAction = false;

  Future<void> _handleLike(bool alreadyLiked) async {
    if (_busyAction || alreadyLiked) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para curtir.'),
        ),
      );
      return;
    }

    setState(() {
      _liked = true;
      _busyAction = true;
    });
    try {
      await ref.read(interactionRepositoryProvider).publishReaction(
        targetEventId: widget.post.id,
        targetPubKey: widget.post.authorPubKey,
        targetKind: NostrKinds.shortTextNote,
        signer: session.signer!,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _liked = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao enviar reação NIP-25: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _handleRepost(bool alreadyReposted) async {
    if (_busyAction || alreadyReposted) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com uma conta NOSTR na aba Perfil para repostar.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _reposted = true;
      _busyAction = true;
    });
    try {
      await ref.read(interactionRepositoryProvider).publishRepost(
        targetEventId: widget.post.id,
        targetPubKey: widget.post.authorPubKey,
        targetKind: NostrKinds.shortTextNote,
        signer: session.signer!,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _reposted = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao repostar (NIP-18): $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  void _handleZap(UserProfileEntity? profile, String authorLabel) {
    final lud16 = profile?.lud16;
    if (lud16 == null || lud16.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Este autor não configurou endereço Lightning (lud16) no perfil kind: 0.',
          ),
        ),
      );
      return;
    }

    showDialog<void>(
      context: context,
      builder: (_) => ZapDialog(
        recipientPubKey: widget.post.authorPubKey,
        recipientName: authorLabel,
        lud16: lud16,
        targetEventId: widget.post.id,
        targetAddress: widget.post.referencedWorkCoordinate,
      ),
    );
  }

  Future<void> _handleDelete() async {
    if (_busyAction) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted || !session.isAuthenticated) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Excluir post (NIP-09)?'),
        content: const Text(
          'Um evento de exclusão (kind: 5) será enviado aos relays solicitando a remoção deste post.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _busyAction = true);
    try {
      await ref.read(libraryRepositoryProvider).publishDeletion(
        signer: session.signer!,
        eventIds: [widget.post.id],
        kinds: const [NostrKinds.shortTextNote],
        reason: 'Deleted by author',
      );
      ref.read(deletedEventIdsProvider.notifier).markDeleted(widget.post.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Exclusão NIP-09 enviada aos relays.')),
      );
      widget.onDeleted?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao excluir post: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  void _openAuthorProfile() {
    if (!widget.enableProfileNavigation) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(pubKeyHex: widget.post.authorPubKey),
      ),
    );
  }

  void _openThread() {
    if (widget.onReplyTap != null) {
      widget.onReplyTap!();
      return;
    }
    if (!widget.enableThreadNavigation) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PostThreadScreen(rootPost: widget.post),
      ),
    );
  }

  void _openReferencedWork(
    AddressableCoordinate coord,
    WorkEntity? resolvedWork,
  ) {
    final targetWork =
        resolvedWork ??
        WorkEntity(
          id: coord.identifier,
          coordinate: coord,
          creatorPubKey: coord.pubkey,
          title: coord.identifier,
          updatedAt: widget.post.createdAt,
        );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkDetailScreen(work: targetWork),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final theme = Theme.of(context);
    final icons = ref.watch(daoIconsProvider);
    final themeConfig = ref.watch(daoThemeConfigProvider);
    final profileAsync = ref.watch(profileByPubKeyProvider(post.authorPubKey));
    final profile = profileAsync.value;
    final authSession = ref.watch(authControllerProvider).value;
    final isOwnPost =
        authSession?.pubKeyHex?.toLowerCase() ==
        post.authorPubKey.toLowerCase();

    final summary =
        ref.watch(postInteractionSummaryProvider(post.id)).value ??
        const InteractionSummary();
    final isLiked = _liked || summary.likedByCurrentUser;
    final isReposted = _reposted || summary.repostedByCurrentUser;
    final likesCount =
        summary.likesCount + (_liked && !summary.likedByCurrentUser ? 1 : 0);
    final repostsCount =
        summary.repostsCount +
        (_reposted && !summary.repostedByCurrentUser ? 1 : 0);
    final zapSats = summary.zapsSatsTotal;

    final referencedCoord = post.referencedWorkCoordinate;
    final resolvedWork = referencedCoord != null
        ? ref.watch(workByCoordinateProvider(referencedCoord)).value
        : null;

    final shortNpub = Nip19Helper.formatShortPubKey(post.authorPubKey);
    final authorLabel =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName != post.authorPubKey
        ? profile.preferredName
        : shortNpub;

    final bodyWithMedia = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (post.displayContent.isNotEmpty)
          Text(
            post.displayContent,
            maxLines: widget.fullContent ? null : 8,
            overflow: widget.fullContent ? null : TextOverflow.ellipsis,
          ),
        if (post.hasImages) ...[
          if (post.displayContent.isNotEmpty) const SizedBox(height: 10),
          DoubleTapHeartOverlay(
            onDoubleTap: () => _handleLike(isLiked),
            child: _PostMediaCarousel(images: post.imageMedia),
          ),
        ],
        if (post.hasVideos) ...[
          if (post.displayContent.isNotEmpty || post.hasImages)
            const SizedBox(height: 10),
          VideoPlayerCard(
            videoUrl: post.videoMedia.first.url,
            isActive: true,
            autoPlay: false,
            aspectRatio: 16 / 9,
          ),
        ],
      ],
    );

    final bodyContent = post.hasSpoilerWarning
        ? SpoilerShield(warning: post.spoilerWarning!, child: bodyWithMedia)
        : bodyWithMedia;

    final isBookmarked = ref.watch(
      postBookmarksProvider.select((b) => b.isBookmarked(post.id)),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: widget.enableProfileNavigation
                        ? _openAuthorProfile
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(1.8),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [
                                  themeConfig.primaryColor,
                                  themeConfig.secondaryColor,
                                ],
                              ),
                            ),
                            child: CircleAvatar(
                              radius: 16,
                              backgroundColor: theme.colorScheme.surface,
                              foregroundImage: profile?.pictureUrl != null
                                  ? ResizeImage.resizeIfNeeded(
                                      128,
                                      null,
                                      NetworkImage(profile!.pictureUrl!),
                                    )
                                  : null,
                              child: Text(
                                authorLabel.isNotEmpty
                                    ? authorLabel.characters.first.toUpperCase()
                                    : '?',
                                style: theme.textTheme.labelMedium,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        authorLabel,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (profile?.nip05Verified == true) ...[
                                      const SizedBox(width: 4),
                                      Tooltip(
                                        message:
                                            'NIP-05 verificado: ${profile!.nip05}',
                                        child: Icon(
                                          Icons.verified,
                                          size: 15,
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  profile?.nip05 ?? shortNpub,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _formatRelativeTime(post.createdAt),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (referencedCoord != null) ...[
              const SizedBox(height: 8),
              ActionChip(
                avatar: const Icon(Icons.auto_stories_outlined, size: 16),
                label: Text(
                  'Obra: ${resolvedWork?.title ?? referencedCoord.identifier}',
                  overflow: TextOverflow.ellipsis,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    _openReferencedWork(referencedCoord, resolvedWork),
              ),
            ],
            const SizedBox(height: 10),
            if (widget.enableThreadNavigation && !post.hasSpoilerWarning)
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: _openThread,
                child: SizedBox(width: double.infinity, child: bodyContent),
              )
            else
              bodyContent,
            if (post.hasPoll && !post.hasSpoilerWarning)
              PollCardWidget(post: post),
            if (post.hasQuote && !post.hasSpoilerWarning)
              QuotedPostEmbed(quotedEventId: post.quotedEventId!),
            if (post.tags.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: post.tags
                    .take(5)
                    .map(
                      (tag) => InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () {
                          if (widget.onHashtagTap != null) {
                            widget.onHashtagTap!(tag.name);
                          } else {
                            ref
                                .read(activeHashtagFilterProvider.notifier)
                                .selectTag(tag.name);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 1,
                          ),
                          child: Text(
                            '#${tag.name}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                _ActionCounterButton(
                  tooltip: 'Curtir (NIP-25)',
                  icon: isLiked ? icons.likeFilled : icons.like,
                  color: isLiked ? Colors.redAccent : null,
                  label: likesCount > 0 ? _formatCompactCount(likesCount) : null,
                  onPressed: () => _handleLike(isLiked),
                ),
                const SizedBox(width: 2),
                _ActionCounterButton(
                  tooltip: 'Responder / Thread (NIP-10)',
                  icon: icons.comment,
                  onPressed: _openThread,
                ),
                const SizedBox(width: 2),
                _ActionCounterButton(
                  tooltip: 'Repostar (NIP-18)',
                  icon: icons.repost,
                  color: isReposted ? theme.colorScheme.primary : null,
                  label: repostsCount > 0
                      ? _formatCompactCount(repostsCount)
                      : null,
                  onPressed: () => _handleRepost(isReposted),
                ),
                const SizedBox(width: 2),
                _ActionCounterButton(
                  tooltip: 'Citar post (Quote-Repost)',
                  icon: Icons.format_quote_rounded,
                  iconSize: 19,
                  onPressed: () {
                    showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      showDragHandle: true,
                      builder: (_) => PostComposerSheet(quotedPost: post),
                    );
                  },
                ),
                const SizedBox(width: 2),
                _ActionCounterButton(
                  tooltip: 'Enviar Zap (NIP-57)',
                  icon: icons.zap,
                  iconSize: 19,
                  color: (zapSats > 0 || profile?.lud16 != null)
                      ? themeConfig.secondaryColor
                      : null,
                  label: zapSats > 0
                      ? '${_formatCompactCount(zapSats)} sats'
                      : null,
                  onPressed: () => _handleZap(profile, authorLabel),
                ),
                const Spacer(),
                IconButton(
                  tooltip: isBookmarked
                      ? 'Remover dos salvos (NIP-51)'
                      : 'Salvar post (NIP-51)',
                  icon: Icon(
                    isBookmarked
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    size: 18,
                    color: isBookmarked ? theme.colorScheme.primary : null,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final added = await ref
                        .read(postBookmarksProvider.notifier)
                        .toggleBookmark(post);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          added
                              ? 'Post salvo em seus Bookmarks (NIP-51).'
                              : 'Post removido dos salvos.',
                        ),
                      ),
                    );
                  },
                ),
                IconButton(
                  tooltip: 'Compartilhar post',
                  icon: const Icon(Icons.share_outlined, size: 17),
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final snippet = post.displayContent.length > 140
                        ? '${post.displayContent.substring(0, 140)}…'
                        : post.displayContent;
                    final deepLink = DaoStreamDeepLink.buildPostUri(post.id);
                    final nostrRef = DaoStreamDeepLink.buildPostNostrUri(
                      post.id,
                    );
                    final shareText =
                        '$authorLabel no DaoStream:\n$snippet\n$deepLink\n$nostrRef';
                    final openedNative = await ref
                        .read(deviceHardwareServiceProvider)
                        .shareText(
                          text: shareText,
                          subject: 'Post de $authorLabel no DaoStream',
                        );
                    if (!openedNative && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Link/texto do post copiado para compartilhar.',
                          ),
                        ),
                      );
                    }
                  },
                ),
                if (isOwnPost)
                  IconButton(
                    tooltip: 'Excluir post (NIP-09)',
                    icon: const Icon(Icons.delete_outline, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: _handleDelete,
                  ),
                if (!isOwnPost && widget.onMuteAuthor != null)
                  IconButton(
                    tooltip: 'Silenciar autor (NIP-51)',
                    icon: const Icon(Icons.person_off_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onMuteAuthor,
                  ),
                if (!isOwnPost && widget.onReport != null)
                  IconButton(
                    tooltip: 'Denunciar (NIP-56)',
                    icon: const Icon(Icons.flag_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onReport,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatCompactCount(int value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    return '$value';
  }

  String _formatRelativeTime(DateTime timestamp) {
    final now = DateTime.now().toUtc();
    final diff = now.difference(timestamp.toUtc());

    if (diff.isNegative || diff.inSeconds < 60) return 'agora';
    if (diff.inMinutes < 60) return 'há ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'há ${diff.inHours} h';
    if (diff.inDays < 7) return 'há ${diff.inDays} d';

    final local = timestamp.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    return '$dd/$mm/${local.year}';
  }
}

class _ActionCounterButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final double iconSize;
  final Color? color;
  final String? label;
  final VoidCallback onPressed;

  const _ActionCounterButton({
    required this.tooltip,
    required this.icon,
    this.iconSize = 18,
    this.color,
    this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: iconSize,
                color: color ?? theme.colorScheme.onSurfaceVariant,
              ),
              if (label != null) ...[
                const SizedBox(width: 4),
                Text(
                  label!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: color ?? theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Carrossel horizontal de fotos (até 4 imagens) com contador `1/N`, indicadores
/// e lightbox fullscreen com pinch-to-zoom (`InteractiveViewer`).
class _PostMediaCarousel extends StatefulWidget {
  final List<MediaAsset> images;

  const _PostMediaCarousel({required this.images});

  @override
  State<_PostMediaCarousel> createState() => _PostMediaCarouselState();
}

class _PostMediaCarouselState extends State<_PostMediaCarousel> {
  final _pageController = PageController();
  int _pageIndex = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _openLightbox(int initialIndex) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _PostImageLightboxScreen(
          images: widget.images,
          initialIndex: initialIndex,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final count = widget.images.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: Stack(
              children: [
                PageView.builder(
                  controller: _pageController,
                  itemCount: count,
                  onPageChanged: (i) => setState(() => _pageIndex = i),
                  itemBuilder: (_, idx) {
                    final asset = widget.images[idx];
                    return GestureDetector(
                      onTap: () => _openLightbox(idx),
                      child: Image.network(
                        asset.url,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        cacheWidth: 1080,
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
                ),
                if (count > 1)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_pageIndex + 1}/$count',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (count > 1) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List<Widget>.generate(count, (idx) {
              final active = idx == _pageIndex;
              return Container(
                width: active ? 16 : 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: active ? cs.primary : cs.outlineVariant,
                  borderRadius: BorderRadius.circular(4),
                ),
              );
            }),
          ),
        ],
      ],
    );
  }
}

class _PostImageLightboxScreen extends StatefulWidget {
  final List<MediaAsset> images;
  final int initialIndex;

  const _PostImageLightboxScreen({
    required this.images,
    required this.initialIndex,
  });

  @override
  State<_PostImageLightboxScreen> createState() =>
      _PostImageLightboxScreenState();
}

class _PostImageLightboxScreenState extends State<_PostImageLightboxScreen> {
  late final PageController _controller;
  late int _current;

  @override
  void initState() {
    super.initState();
    _current = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_current + 1} / ${widget.images.length}'),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.images.length,
        onPageChanged: (i) => setState(() => _current = i),
        itemBuilder: (_, idx) => Center(
          child: InteractiveViewer(
            minScale: 0.8,
            maxScale: 4.0,
            child: Image.network(
              widget.images[idx].url,
              fit: BoxFit.contain,
              cacheWidth: 1440,
            ),
          ),
        ),
      ),
    );
  }
}

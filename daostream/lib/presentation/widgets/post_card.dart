import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/user_profile.dart';
import '../controllers/auth_controller.dart';
import '../controllers/profile_controller.dart';
import 'spoiler_shield.dart';
import 'zap_dialog.dart';

class PostCard extends ConsumerStatefulWidget {
  final PostEntity post;
  final VoidCallback? onReport;
  final VoidCallback? onMuteAuthor;

  const PostCard({
    super.key,
    required this.post,
    this.onReport,
    this.onMuteAuthor,
  });

  @override
  ConsumerState<PostCard> createState() => _PostCardState();
}

class _PostCardState extends ConsumerState<PostCard> {
  bool _liked = false;
  bool _reposted = false;
  bool _busyAction = false;

  Future<void> _handleLike() async {
    if (_busyAction || _liked) return;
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

  Future<void> _handleRepost() async {
    if (_busyAction || _reposted) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para repostar.'),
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

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final theme = Theme.of(context);
    final profileAsync = ref.watch(profileByPubKeyProvider(post.authorPubKey));
    final profile = profileAsync.value;
    final shortNpub = Nip19Helper.formatShortPubKey(post.authorPubKey);
    final authorLabel = profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName != post.authorPubKey
        ? profile.preferredName
        : shortNpub;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  foregroundImage: profile?.pictureUrl != null
                      ? NetworkImage(profile!.pictureUrl!)
                      : null,
                  child: Text(
                    authorLabel.isNotEmpty
                        ? authorLabel.characters.first.toUpperCase()
                        : '?',
                    style: theme.textTheme.labelMedium,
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
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (profile?.nip05Verified == true) ...[
                            const SizedBox(width: 4),
                            Tooltip(
                              message: 'NIP-05 verificado: ${profile!.nip05}',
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
                const SizedBox(width: 8),
                Text(
                  _formatRelativeTime(post.createdAt),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (post.referencedWorkCoordinate != null) ...[
              const SizedBox(height: 8),
              Chip(
                avatar: const Icon(Icons.auto_stories_outlined, size: 16),
                label: Text(
                  'Obra: ${post.referencedWorkCoordinate!.identifier}',
                  overflow: TextOverflow.ellipsis,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
            const SizedBox(height: 10),
            if (post.hasSpoilerWarning)
              SpoilerShield(
                warning: post.spoilerWarning!,
                child: Text(
                  post.content,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            else
              Text(
                post.content,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
              ),
            if (post.tags.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: post.tags
                    .take(5)
                    .map(
                      (tag) => Text(
                        '#${tag.name}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton(
                  tooltip: 'Curtir (NIP-25)',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _liked ? Icons.favorite : Icons.favorite_border,
                    size: 18,
                    color: _liked ? Colors.redAccent : null,
                  ),
                  onPressed: _handleLike,
                ),
                IconButton(
                  tooltip: 'Repostar (NIP-18)',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.repeat,
                    size: 18,
                    color: _reposted ? theme.colorScheme.primary : null,
                  ),
                  onPressed: _handleRepost,
                ),
                IconButton(
                  tooltip: 'Enviar Zap (NIP-57)',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.bolt,
                    size: 19,
                    color: profile?.lud16 != null ? Colors.amber : null,
                  ),
                  onPressed: () => _handleZap(profile, authorLabel),
                ),
                const Spacer(),
                if (widget.onMuteAuthor != null)
                  IconButton(
                    tooltip: 'Silenciar autor (NIP-51)',
                    icon: const Icon(Icons.person_off_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onMuteAuthor,
                  ),
                if (widget.onReport != null)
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

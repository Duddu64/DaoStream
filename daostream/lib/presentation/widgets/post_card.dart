import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/post.dart';
import '../controllers/profile_controller.dart';
import 'spoiler_shield.dart';

class PostCard extends ConsumerWidget {
  final PostEntity post;
  final VoidCallback? onReport;

  const PostCard({
    super.key,
    required this.post,
    this.onReport,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                if (onReport != null)
                  IconButton(
                    tooltip: 'Denunciar (NIP-56)',
                    icon: const Icon(Icons.flag_outlined, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: onReport,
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

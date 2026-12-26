import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/services/device_hardware_service.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/follow_controller.dart';
import '../controllers/interaction_controller.dart';
import '../controllers/profile_controller.dart';
import '../controllers/user_profile_controller.dart';
import '../widgets/creator_clips_grid_tab.dart';
import '../widgets/post_card.dart';
import '../widgets/qr_code_sheet.dart';
import '../widgets/spoiler_shield.dart';
import '../widgets/work_card.dart';
import '../widgets/zap_dialog.dart';
import 'messages_screen.dart';
import 'work_detail_screen.dart';

/// Tela de perfil público de qualquer autor/criador NOSTR.
///
/// Exibe banner, avatar, bio, NIP-05 verificado, ações sociais (Seguir NIP-02,
/// DM NIP-17, Zap NIP-57) e abas de Posts (`kind: 1`), Obras (`kind: 35001`)
/// e Reviews (`kind: 35003`).
class UserProfileScreen extends ConsumerStatefulWidget {
  final String pubKeyHex;

  const UserProfileScreen({super.key, required this.pubKeyHex});

  @override
  ConsumerState<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends ConsumerState<UserProfileScreen> {
  Future<void> _toggleFollow() async {
    try {
      final nowFollowing = await ref
          .read(followControllerProvider.notifier)
          .toggleFollow(widget.pubKeyHex);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nowFollowing
                ? 'Agora você segue este usuário (NIP-02).'
                : 'Você deixou de seguir este usuário (NIP-02).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  void _openZap(UserProfileEntity? profile, String displayName) {
    final lud16 = profile?.lud16;
    if (lud16 == null || lud16.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Este usuário não configurou endereço Lightning (lud16).',
          ),
        ),
      );
      return;
    }

    showDialog<void>(
      context: context,
      builder: (_) => ZapDialog(
        recipientPubKey: widget.pubKeyHex,
        recipientName: displayName,
        lud16: lud16,
      ),
    );
  }

  Future<void> _deleteReview(ReviewEntity review) async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted || !session.isAuthenticated) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir review (NIP-09)?'),
        content: const Text(
          'Um evento de exclusão (kind: 5) será enviado aos relays solicitando a remoção desta avaliação.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    try {
      await ref.read(libraryRepositoryProvider).publishDeletion(
        signer: session.signer!,
        eventIds: [review.id],
        coordinates: [review.coordinate],
        kinds: const [NostrKinds.daoStreamReview],
        reason: 'Deleted by author',
      );
      ref.read(deletedEventIdsProvider.notifier).markDeleted(review.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Exclusão NIP-09 enviada aos relays.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao excluir review: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final normalizedPk = widget.pubKeyHex.trim().toLowerCase();
    final theme = Theme.of(context);
    final profile = ref.watch(profileByPubKeyProvider(normalizedPk)).value;
    final authSession = ref.watch(authControllerProvider).value;
    final followState = ref.watch(followControllerProvider);

    final isSelf = authSession?.pubKeyHex?.toLowerCase() == normalizedPk;
    final isFollowing = followState.isFollowing(normalizedPk);
    final npub = Nip19Helper.tryEncodeNpub(normalizedPk) ?? normalizedPk;
    final shortNpub = Nip19Helper.formatShortPubKey(normalizedPk);
    final displayName =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName.toLowerCase() != normalizedPk
        ? profile.preferredName
        : shortNpub;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverAppBar(
              expandedHeight: 160,
              pinned: true,
              title: Text(displayName),
              actions: [
                IconButton(
                  tooltip: 'QR Code do perfil',
                  icon: const Icon(Icons.qr_code_2_rounded),
                  onPressed: () => showProfileQrSheet(
                    context,
                    ref,
                    pubKeyHex: normalizedPk,
                    displayName: displayName,
                    pictureUrl: profile?.pictureUrl,
                  ),
                ),
                IconButton(
                  tooltip: 'Compartilhar perfil',
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () async {
                    final daoLink = DaoStreamDeepLink.buildProfileUri(
                      normalizedPk,
                    );
                    final openedNative = await ref
                        .read(deviceHardwareServiceProvider)
                        .shareText(
                          text: '$displayName no DaoStream\n$daoLink\nnostr:$npub',
                          subject: 'Perfil de $displayName no DaoStream',
                        );
                    if (!openedNative && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Link do perfil copiado!')),
                      );
                    }
                  },
                ),
              ],
              flexibleSpace: FlexibleSpaceBar(
                background: profile?.bannerUrl != null &&
                        profile!.bannerUrl!.isNotEmpty
                    ? Image.network(
                        profile.bannerUrl!,
                        fit: BoxFit.cover,
                        cacheWidth: 1080,
                        errorBuilder: (_, _, _) => _BannerPlaceholder(theme),
                      )
                    : _BannerPlaceholder(theme),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        CircleAvatar(
                          radius: 32,
                          backgroundColor: theme.colorScheme.primaryContainer,
                          foregroundImage: profile?.pictureUrl != null
                              ? ResizeImage.resizeIfNeeded(
                                  256,
                                  null,
                                  NetworkImage(profile!.pictureUrl!),
                                )
                              : null,
                          child: Text(
                            displayName.isNotEmpty
                                ? displayName.characters.first.toUpperCase()
                                : '?',
                            style: theme.textTheme.headlineSmall,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      style: theme.textTheme.titleLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (profile?.nip05Verified == true) ...[
                                    const SizedBox(width: 6),
                                    Tooltip(
                                      message:
                                          'NIP-05 verificado: ${profile!.nip05}',
                                      child: Icon(
                                        Icons.verified,
                                        size: 18,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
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
                    if (profile?.about != null &&
                        profile!.about!.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(profile.about!.trim()),
                    ],
                    if (profile?.lud16 != null &&
                        profile!.lud16!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.bolt, size: 16, color: Colors.amber),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              profile.lud16!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (!isSelf)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          isFollowing
                              ? OutlinedButton.icon(
                                  onPressed: followState.isUpdating
                                      ? null
                                      : _toggleFollow,
                                  icon: const Icon(Icons.check, size: 18),
                                  label: const Text('Seguindo'),
                                )
                              : FilledButton.icon(
                                  onPressed: followState.isUpdating
                                      ? null
                                      : _toggleFollow,
                                  icon: const Icon(
                                    Icons.person_add_alt_1_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Seguir'),
                                ),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => MessagesScreen(
                                    initialRecipientPubKey: normalizedPk,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.mail_outline, size: 18),
                            label: const Text('Mensagem'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _openZap(profile, displayName),
                            icon: Icon(
                              Icons.bolt,
                              size: 18,
                              color: profile?.lud16 != null
                                  ? Colors.amber
                                  : null,
                            ),
                            label: const Text('Zap'),
                          ),
                        ],
                      )
                    else
                      Chip(
                        avatar: const Icon(Icons.person_outline, size: 16),
                        label: const Text('Este é o seu perfil público'),
                      ),
                  ],
                ),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _TabBarHeaderDelegate(
                TabBar(
                  tabs: const [
                    Tab(text: 'Posts'),
                    Tab(text: 'Clipes'),
                    Tab(text: 'Obras'),
                    Tab(text: 'Reviews'),
                  ],
                ),
                theme.colorScheme.surface,
              ),
            ),
          ],
          body: TabBarView(
            children: [
              _UserPostsTab(pubKeyHex: normalizedPk),
              CreatorClipsGridTab(
                pubKeyHex: normalizedPk,
                isOwnProfile: isSelf,
              ),
              _UserWorksTab(pubKeyHex: normalizedPk),
              _UserReviewsTab(
                pubKeyHex: normalizedPk,
                isSelf: isSelf,
                onDeleteReview: _deleteReview,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BannerPlaceholder extends StatelessWidget {
  final ThemeData theme;

  const _BannerPlaceholder(this.theme);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.primaryContainer,
            theme.colorScheme.secondaryContainer,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
    );
  }
}

class _TabBarHeaderDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  final Color backgroundColor;

  _TabBarHeaderDelegate(this.tabBar, this.backgroundColor);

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
    return Material(
      color: backgroundColor,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _TabBarHeaderDelegate oldDelegate) =>
      tabBar != oldDelegate.tabBar ||
      backgroundColor != oldDelegate.backgroundColor;
}

class _UserPostsTab extends ConsumerWidget {
  final String pubKeyHex;

  const _UserPostsTab({required this.pubKeyHex});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final postsAsync = ref.watch(userPostsProvider(pubKeyHex));
    return postsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Erro ao carregar posts: $err')),
      data: (posts) {
        if (posts.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nenhum post publicado por este autor.'),
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: posts.length,
          itemBuilder: (context, index) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: PostCard(
              key: ValueKey(posts[index].id),
              post: posts[index],
              enableProfileNavigation: false,
            ),
          ),
        );
      },
    );
  }
}

class _UserWorksTab extends ConsumerWidget {
  final String pubKeyHex;

  const _UserWorksTab({required this.pubKeyHex});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final worksAsync = ref.watch(userWorksProvider(pubKeyHex));
    return worksAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Erro ao carregar obras: $err')),
      data: (works) {
        if (works.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nenhuma obra publicada por este criador.'),
            ),
          );
        }

        final width = MediaQuery.sizeOf(context).width;
        final crossAxisCount = width >= 960 ? 4 : (width >= 600 ? 3 : 2);
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 0.62,
          ),
          itemCount: works.length,
          itemBuilder: (context, index) {
            final work = works[index];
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
        );
      },
    );
  }
}

class _UserReviewsTab extends ConsumerWidget {
  final String pubKeyHex;
  final bool isSelf;
  final Future<void> Function(ReviewEntity review) onDeleteReview;

  const _UserReviewsTab({
    required this.pubKeyHex,
    required this.isSelf,
    required this.onDeleteReview,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reviewsAsync = ref.watch(userReviewsProvider(pubKeyHex));
    final deletedIds = ref.watch(deletedEventIdsProvider);

    return reviewsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Erro ao carregar reviews: $err')),
      data: (reviews) {
        final visible = reviews
            .where((r) => !deletedIds.contains(r.id.toLowerCase()))
            .toList(growable: false);
        if (visible.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nenhuma review publicada por este usuário.'),
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: visible.length,
          itemBuilder: (context, index) {
            final review = visible[index];
            final workCoord = review.workCoordinate;
            final resolvedWork = workCoord != null
                ? ref.watch(workByCoordinateProvider(workCoord)).value
                : null;

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.star_rounded,
                            size: 18, color: Colors.amber),
                        const SizedBox(width: 4),
                        Text(
                          '${review.normalizedScore10.toStringAsFixed(1)}/10',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(width: 10),
                        if (workCoord != null)
                          Expanded(
                            child: ActionChip(
                              avatar: const Icon(
                                Icons.auto_stories_outlined,
                                size: 14,
                              ),
                              label: Text(
                                resolvedWork?.title ?? workCoord.identifier,
                                overflow: TextOverflow.ellipsis,
                              ),
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                final targetWork =
                                    resolvedWork ??
                                    WorkEntity(
                                      id: workCoord.identifier,
                                      coordinate: workCoord,
                                      creatorPubKey: workCoord.pubkey,
                                      title: workCoord.identifier,
                                      updatedAt: review.createdAt,
                                    );
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        WorkDetailScreen(work: targetWork),
                                  ),
                                );
                              },
                            ),
                          )
                        else
                          const Spacer(),
                        if (isSelf)
                          IconButton(
                            tooltip: 'Excluir review (NIP-09)',
                            icon: const Icon(Icons.delete_outline, size: 18),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onDeleteReview(review),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (review.hasSpoilerWarning)
                      SpoilerShield(
                        warning: review.spoilerWarning!,
                        child: Text(review.content),
                      )
                    else
                      Text(review.content),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

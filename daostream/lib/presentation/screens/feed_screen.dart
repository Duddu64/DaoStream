import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/post.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';
import '../widgets/post_card.dart';
import '../widgets/post_composer_sheet.dart';
import 'messages_screen.dart';

class FeedScreen extends ConsumerWidget {
  const FeedScreen({super.key});

  Future<void> _openComposer(BuildContext context) async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const PostComposerSheet(),
    );
  }

  Future<void> _reportPost(
    BuildContext context,
    WidgetRef ref,
    PostEntity post,
  ) async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para denunciar.'),
        ),
      );
      return;
    }

    final category = await showDialog<ReportCategory>(
      context: context,
      builder: (dialogCtx) => SimpleDialog(
        title: const Text('Denunciar conteúdo (NIP-56)'),
        children: [
          for (final cat in const [
            ReportCategory.spam,
            ReportCategory.nudity,
            ReportCategory.copyright,
            ReportCategory.illegal,
            ReportCategory.other,
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogCtx).pop(cat),
              child: Text(cat.wireValue.toUpperCase()),
            ),
        ],
      ),
    );

    if (category == null || !context.mounted) return;
    try {
      await ref.read(libraryRepositoryProvider).publishReport(
        signer: session.signer!,
        category: category,
        targetPubKey: post.authorPubKey,
        targetEventId: post.id,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Denúncia NIP-56 enviada aos relays.')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Falha ao enviar denúncia: $e')),
      );
    }
  }

  Future<void> _muteAuthor(
    BuildContext context,
    WidgetRef ref,
    String authorPubKey,
  ) async {
    ref.read(mutedPubKeysProvider.notifier).mutePubKey(authorPubKey);
    final muted = ref.read(mutedPubKeysProvider);

    final session = ref.read(authControllerProvider).value;
    if (session != null && session.isAuthenticated) {
      try {
        await ref.read(libraryRepositoryProvider).saveMuteList(
          muteList: MuteListEntity(
            ownerPubKey: session.pubKeyHex!,
            mutedPubKeys: muted,
            updatedAt: DateTime.now().toUtc(),
          ),
          signer: session.signer!,
        );
      } catch (_) {
        // Silenciamento local permanece ativo mesmo offline.
      }
    }

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Autor silenciado (NIP-51).')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(manhuaFeedProvider);
    final mode = ref.watch(feedTimelineModeProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('DaoStream'),
        actions: [
          IconButton(
            tooltip: 'Mensagens privadas (NIP-17)',
            icon: const Icon(Icons.mail_outline),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const MessagesScreen()),
              );
            },
          ),
          IconButton(
            tooltip: 'Atualizar feed',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.read(manhuaFeedProvider.notifier).refresh(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openComposer(context),
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Postar'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<FeedTimelineMode>(
                segments: const [
                  ButtonSegment(
                    value: FeedTimelineMode.global,
                    label: Text('Global'),
                    icon: Icon(Icons.public, size: 16),
                  ),
                  ButtonSegment(
                    value: FeedTimelineMode.following,
                    label: Text('Seguindo (NIP-02)'),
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
          Expanded(
            child: feedAsync.when(
              loading: () => const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('Conectando aos relays NOSTR...'),
                  ],
                ),
              ),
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
                          height: MediaQuery.sizeOf(context).height * 0.55,
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.menu_book_outlined, size: 48),
                                  const SizedBox(height: 12),
                                  Text(
                                    mode == FeedTimelineMode.following
                                        ? 'Nenhum post das contas que você segue.'
                                        : 'Nenhum post encontrado ainda.',
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    mode == FeedTimelineMode.following
                                        ? 'Conecte sua conta na aba Perfil ou mude para o feed Global.'
                                        : 'Puxe para atualizar ou publique o primeiro post.',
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

                return RefreshIndicator(
                  onRefresh: () =>
                      ref.read(manhuaFeedProvider.notifier).refresh(),
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                    itemCount: posts.length,
                    itemBuilder: (context, index) {
                      final post = posts[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: PostCard(
                          key: ValueKey(post.id),
                          post: post,
                          onMuteAuthor: () =>
                              _muteAuthor(context, ref, post.authorPubKey),
                          onReport: () => _reportPost(context, ref, post),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

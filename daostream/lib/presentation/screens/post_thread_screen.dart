import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/post.dart';
import '../controllers/auth_controller.dart';
import '../controllers/interaction_controller.dart';
import '../controllers/profile_controller.dart';
import '../widgets/post_card.dart';

/// Tela de Thread NIP-10 (`kind: 1` com marcadores `root` e `reply`).
class PostThreadScreen extends ConsumerStatefulWidget {
  final PostEntity rootPost;

  const PostThreadScreen({super.key, required this.rootPost});

  @override
  ConsumerState<PostThreadScreen> createState() => _PostThreadScreenState();
}

class _PostThreadScreenState extends ConsumerState<PostThreadScreen> {
  final _replyController = TextEditingController();
  final _spoilerController = TextEditingController();
  final List<PostEntity> _optimisticReplies = <PostEntity>[];
  late PostEntity _replyTarget;
  bool _hasSpoiler = false;
  bool _submitting = false;

  String get _threadRootId => widget.rootPost.rootEventId ?? widget.rootPost.id;

  @override
  void initState() {
    super.initState();
    _replyTarget = widget.rootPost;
  }

  @override
  void dispose() {
    _replyController.dispose();
    _spoilerController.dispose();
    super.dispose();
  }

  Future<void> _sendReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _submitting) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para responder.'),
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final created = await ref.read(feedRepositoryProvider).publishReply(
        parentPost: _replyTarget,
        content: text,
        signer: session.signer!,
        spoilerWarning: _hasSpoiler
            ? (_spoilerController.text.trim().isEmpty
                  ? 'Spoiler'
                  : _spoilerController.text.trim())
            : null,
      );
      if (!mounted) return;
      _replyController.clear();
      _spoilerController.clear();
      setState(() {
        _hasSpoiler = false;
        _replyTarget = widget.rootPost;
        if (!_optimisticReplies.any((p) => p.id == created.id)) {
          _optimisticReplies.add(created);
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar resposta NIP-10: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final repliesAsync = ref.watch(postThreadRepliesProvider(_threadRootId));
    final deletedIds = ref.watch(deletedEventIdsProvider);

    final remoteReplies = repliesAsync.value ?? const <PostEntity>[];
    final mergedById = <String, PostEntity>{
      for (final r in remoteReplies) r.id: r,
      for (final r in _optimisticReplies) r.id: r,
    }..removeWhere(
        (id, _) =>
            id == widget.rootPost.id || deletedIds.contains(id.toLowerCase()),
      );
    final replies = mergedById.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    final targetProfile = ref
        .watch(profileByPubKeyProvider(_replyTarget.authorPubKey))
        .value;
    final targetLabel =
        targetProfile?.preferredName.isNotEmpty == true &&
            targetProfile!.preferredName != _replyTarget.authorPubKey
        ? targetProfile.preferredName
        : Nip19Helper.formatShortPubKey(_replyTarget.authorPubKey);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Thread'),
        actions: [
          IconButton(
            tooltip: 'Atualizar respostas',
            icon: const Icon(Icons.refresh),
            onPressed: () =>
                ref.invalidate(postThreadRepliesProvider(_threadRootId)),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
              children: [
                PostCard(
                  post: widget.rootPost,
                  enableThreadNavigation: false,
                  fullContent: true,
                  onReplyTap: () => setState(() => _replyTarget = widget.rootPost),
                  onDeleted: () {
                    if (mounted) Navigator.of(context).maybePop();
                  },
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(
                      'Respostas (${replies.length})',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (repliesAsync.isLoading) ...[
                      const SizedBox(width: 10),
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                if (replies.isEmpty && !repliesAsync.isLoading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'Ainda não há respostas nesta thread. Seja o primeiro a comentar!',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else
                  for (final reply in replies)
                    Padding(
                      padding: EdgeInsets.only(
                        left: (reply.replyToEventId != null &&
                                reply.replyToEventId != _threadRootId)
                            ? 20
                            : 0,
                        bottom: 10,
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(
                              color: theme.colorScheme.outlineVariant,
                              width: 2,
                            ),
                          ),
                        ),
                        padding: const EdgeInsets.only(left: 8),
                        child: PostCard(
                          key: ValueKey(reply.id),
                          post: reply,
                          enableThreadNavigation: false,
                          fullContent: true,
                          onReplyTap: () =>
                              setState(() => _replyTarget = reply),
                        ),
                      ),
                    ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Material(
              elevation: 4,
              color: theme.colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_replyTarget.id != widget.rootPost.id)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InputChip(
                          label: Text('Respondendo a $targetLabel'),
                          visualDensity: VisualDensity.compact,
                          onDeleted: () =>
                              setState(() => _replyTarget = widget.rootPost),
                        ),
                      ),
                    if (_hasSpoiler)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: TextField(
                          controller: _spoilerController,
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: 'Aviso de spoiler (NIP-36)...',
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Marcar spoiler (NIP-36)',
                          icon: Icon(
                            _hasSpoiler
                                ? Icons.visibility_off
                                : Icons.visibility_off_outlined,
                            color: _hasSpoiler
                                ? theme.colorScheme.primary
                                : null,
                          ),
                          onPressed: () =>
                              setState(() => _hasSpoiler = !_hasSpoiler),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _replyController,
                            minLines: 1,
                            maxLines: 4,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _sendReply(),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Responder a $targetLabel...',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: 'Enviar resposta NIP-10',
                          onPressed: _submitting ? null : _sendReply,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.send_rounded, size: 18),
                        ),
                      ],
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
}

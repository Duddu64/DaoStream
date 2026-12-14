import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/nostr/nostr_parsers.dart';
import '../../../core/providers/network.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/work_detail_controller.dart';
import '../spoiler_shield.dart';

class ReaderChapterCommentsSheet extends ConsumerStatefulWidget {
  final AddressableCoordinate chapterCoordinate;
  final String chapterTitle;

  const ReaderChapterCommentsSheet({
    super.key,
    required this.chapterCoordinate,
    required this.chapterTitle,
  });

  @override
  ConsumerState<ReaderChapterCommentsSheet> createState() =>
      _ReaderChapterCommentsSheetState();
}

class _ReaderChapterCommentsSheetState
    extends ConsumerState<ReaderChapterCommentsSheet> {
  final _controller = TextEditingController();
  bool _isSpoiler = true;
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com sua conta NOSTR na aba Perfil para comentar.',
          ),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await ref.read(workRepositoryProvider).publishComment(
        rootAddress: widget.chapterCoordinate,
        content: text,
        signer: session.signer!,
        spoilerWarning: _isSpoiler ? 'Spoiler: ${widget.chapterTitle}' : null,
      );
      _controller.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao comentar: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commentsAsync = ref.watch(
      addressCommentsProvider(widget.chapterCoordinate),
    );
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Discussão — ${widget.chapterTitle} (NIP-22)',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: commentsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Center(child: Text('Erro: $err')),
                data: (comments) {
                  if (comments.isEmpty) {
                    return const Center(
                      child: Text('Nenhum comentário neste capítulo ainda.'),
                    );
                  }
                  return ListView.separated(
                    itemCount: comments.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final c = comments[index];
                      final body = Text(c.content);
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                Nip19Helper.formatShortPubKey(c.authorPubKey),
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                              const SizedBox(height: 4),
                              if (c.hasSpoilerWarning)
                                SpoilerShield(
                                  warning: c.spoilerWarning!,
                                  child: body,
                                )
                              else
                                body,
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FilterChip(
                  label: const Text('Spoiler'),
                  selected: _isSpoiler,
                  onSelected: (v) => setState(() => _isSpoiler = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    decoration: const InputDecoration(
                      hintText: 'Comente sobre este capítulo...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

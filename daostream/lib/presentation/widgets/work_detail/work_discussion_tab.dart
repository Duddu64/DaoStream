import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/nostr/nostr_parsers.dart';
import '../../../core/providers/network.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/work_detail_controller.dart';
import '../spoiler_shield.dart';

class WorkDiscussionTab extends ConsumerStatefulWidget {
  final AddressableCoordinate workCoordinate;
  final AsyncValue<List<dynamic>> commentsAsync;

  const WorkDiscussionTab({
    super.key,
    required this.workCoordinate,
    required this.commentsAsync,
  });

  @override
  ConsumerState<WorkDiscussionTab> createState() => _WorkDiscussionTabState();
}

class _WorkDiscussionTabState extends ConsumerState<WorkDiscussionTab> {
  final _textController = TextEditingController();
  bool _spoiler = false;
  bool _sending = false;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para comentar.'),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await ref.read(workRepositoryProvider).publishComment(
        rootAddress: widget.workCoordinate,
        content: text,
        signer: session.signer!,
        spoilerWarning: _spoiler ? 'Spoiler da obra' : null,
      );
      _textController.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar comentário: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commentsAsync = ref.watch(
      addressCommentsProvider(widget.workCoordinate),
    );

    return Column(
      children: [
        Expanded(
          child: commentsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('Erro: $err')),
            data: (comments) {
              if (comments.isEmpty) {
                return const Center(
                  child: Text('Inicie a discussão sobre esta obra (NIP-22).'),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: comments.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final c = comments[index];
                  final body = Text(c.content);
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            Nip19Helper.formatShortPubKey(c.authorPubKey),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                          const SizedBox(height: 6),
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
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('Spoiler'),
                  selected: _spoiler,
                  onSelected: (v) => setState(() => _spoiler = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _textController,
                    decoration: const InputDecoration(
                      hintText: 'Escrever comentário...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _submit,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

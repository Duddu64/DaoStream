import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';

/// Bottom sheet para publicar um novo post NOSTR (`kind: 1`) com hashtags e
/// suporte opcional a spoiler/aviso de conteúdo (NIP-36).
class PostComposerSheet extends ConsumerStatefulWidget {
  const PostComposerSheet({super.key});

  @override
  ConsumerState<PostComposerSheet> createState() => _PostComposerSheetState();
}

class _PostComposerSheetState extends ConsumerState<PostComposerSheet> {
  final _contentController = TextEditingController();
  final _spoilerController = TextEditingController();
  final Set<String> _selectedTags = {'manhua'};
  bool _hasSpoiler = false;
  bool _submitting = false;

  static const _suggestedTags = ['manhua', 'manhwa', 'manga', 'webtoon', 'murim'];

  @override
  void dispose() {
    _contentController.dispose();
    _spoilerController.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final content = _contentController.text.trim();
    if (content.isEmpty) return;

    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Crie ou importe uma conta NOSTR na aba Perfil antes de publicar.',
          ),
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      await ref.read(feedRepositoryProvider).publishPost(
        content: content,
        signer: session.signer!,
        hashtags: _selectedTags.toList(growable: false),
        spoilerWarning: _hasSpoiler
            ? (_spoilerController.text.trim().isEmpty
                  ? 'Spoiler'
                  : _spoilerController.text.trim())
            : null,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ref.read(manhuaFeedProvider.notifier).refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar post: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Novo post na rede NOSTR',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _contentController,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: 'Compartilhe o que está lendo, recomendações ou teorias...',
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            children: _suggestedTags.map((tag) {
              final selected = _selectedTags.contains(tag);
              return FilterChip(
                label: Text('#$tag'),
                selected: selected,
                onSelected: (val) {
                  setState(() {
                    if (val) {
                      _selectedTags.add(tag);
                    } else if (_selectedTags.length > 1) {
                      _selectedTags.remove(tag);
                    }
                  });
                },
              );
            }).toList(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Marcar aviso de spoiler (NIP-36)'),
            value: _hasSpoiler,
            onChanged: (v) => setState(() => _hasSpoiler = v),
          ),
          if (_hasSpoiler)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: _spoilerController,
                decoration: const InputDecoration(
                  hintText: 'Ex.: Spoiler do capítulo 120 de Solo Leveling',
                ),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _submitting ? null : _publish,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded),
              label: Text(_submitting ? 'Publicando...' : 'Publicar'),
            ),
          ),
        ],
      ),
    );
  }
}

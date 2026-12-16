import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/library_controller.dart';

/// Bottom sheet para publicar um novo post NOSTR (`kind: 1`) com hashtags,
/// vínculo opcional a uma obra (`a` tag `35001:pubkey:d`) e suporte a spoiler (NIP-36).
class PostComposerSheet extends ConsumerStatefulWidget {
  final WorkEntity? initialWork;
  final String? initialContent;

  const PostComposerSheet({
    super.key,
    this.initialWork,
    this.initialContent,
  });

  @override
  ConsumerState<PostComposerSheet> createState() => _PostComposerSheetState();
}

class _PostComposerSheetState extends ConsumerState<PostComposerSheet> {
  final _contentController = TextEditingController();
  final _spoilerController = TextEditingController();
  final Set<String> _selectedTags = {'manhua'};
  WorkEntity? _selectedWork;
  bool _hasSpoiler = false;
  bool _submitting = false;

  static const _suggestedTags = ['manhua', 'manhwa', 'manga', 'webtoon', 'murim'];

  @override
  void initState() {
    super.initState();
    _selectedWork = widget.initialWork;
    if (widget.initialContent != null && widget.initialContent!.isNotEmpty) {
      _contentController.text = widget.initialContent!;
    }
  }

  @override
  void dispose() {
    _contentController.dispose();
    _spoilerController.dispose();
    super.dispose();
  }

  List<WorkEntity> _collectAvailableWorks() {
    final byKey = <String, WorkEntity>{};
    for (final work in ref
        .read(localEventStoreProvider)
        .searchWorks(includeNsfw: true)) {
      byKey[work.coordinate.toTagValue()] = work;
    }
    final lib = ref.read(libraryControllerProvider);
    for (final works in lib.worksByCategory.values) {
      for (final work in works) {
        byKey.putIfAbsent(work.coordinate.toTagValue(), () => work);
      }
    }
    final list = byKey.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return list;
  }

  Future<void> _pickWork() async {
    final allWorks = _collectAvailableWorks();
    if (allWorks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nenhuma obra em cache ainda. Abra o catálogo Explorar para carregar obras.',
          ),
        ),
      );
      return;
    }

    final picked = await showModalBottomSheet<WorkEntity>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _WorkPickerSheet(works: allWorks),
    );
    if (picked != null && mounted) {
      setState(() => _selectedWork = picked);
    }
  }

  Future<void> _publish() async {
    final content = _contentController.text.trim();
    if (content.isEmpty) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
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
        referencedWork: _selectedWork?.coordinate,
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
      child: SingleChildScrollView(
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
                hintText:
                    'Compartilhe o que está lendo, recomendações ou teorias...',
              ),
            ),
            const SizedBox(height: 10),
            if (_selectedWork != null)
              InputChip(
                avatar: const Icon(Icons.auto_stories_outlined, size: 16),
                label: Text(
                  'Obra: ${_selectedWork!.title}',
                  overflow: TextOverflow.ellipsis,
                ),
                onDeleted: () => setState(() => _selectedWork = null),
              )
            else
              OutlinedButton.icon(
                onPressed: _pickWork,
                icon: const Icon(Icons.auto_stories_outlined, size: 18),
                label: const Text('Vincular obra (opcional)'),
              ),
            const SizedBox(height: 10),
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
      ),
    );
  }
}

class _WorkPickerSheet extends StatefulWidget {
  final List<WorkEntity> works;

  const _WorkPickerSheet({required this.works});

  @override
  State<_WorkPickerSheet> createState() => _WorkPickerSheetState();
}

class _WorkPickerSheetState extends State<_WorkPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final normalized = _query.trim().toLowerCase();
    final filtered = normalized.isEmpty
        ? widget.works
        : widget.works
              .where(
                (w) =>
                    w.title.toLowerCase().contains(normalized) ||
                    w.coordinate.identifier.toLowerCase().contains(normalized),
              )
              .toList(growable: false);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Selecionar obra',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Buscar por título...',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: filtered.isEmpty
                    ? const Center(child: Text('Nenhuma obra encontrada.'))
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final work = filtered[index];
                          return ListTile(
                            leading: const Icon(Icons.auto_stories_outlined),
                            title: Text(
                              work.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${work.workType.name.toUpperCase()} • ${work.coordinate.identifier}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.of(context).pop(work),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/services/local_file_reader.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/library_controller.dart';

/// Bottom sheet para publicar um novo post NOSTR (`kind: 1`) com hashtags,
/// vínculo opcional a uma obra (`a` tag `35001:pubkey:d`), citação (`q` tag NIP-18),
/// enquete interativa (NIP-88) e suporte a spoiler (NIP-36).
class PostComposerSheet extends ConsumerStatefulWidget {
  final WorkEntity? initialWork;
  final String? initialContent;
  final PostEntity? quotedPost;

  const PostComposerSheet({
    super.key,
    this.initialWork,
    this.initialContent,
    this.quotedPost,
  });

  @override
  ConsumerState<PostComposerSheet> createState() => _PostComposerSheetState();
}

class _PostComposerSheetState extends ConsumerState<PostComposerSheet> {
  final _contentController = TextEditingController();
  final _spoilerController = TextEditingController();
  final Set<String> _selectedTags = {'manhua'};
  final List<LocalImagePayload> _pendingImages = <LocalImagePayload>[];
  final Map<String, UserProfileEntity> _mentionedUsers =
      <String, UserProfileEntity>{};
  final List<TextEditingController> _pollOptionControllers =
      <TextEditingController>[];
  bool _hasPoll = false;
  int _pollDurationHours = 24;
  WorkEntity? _selectedWork;
  bool _hasSpoiler = false;
  bool _submitting = false;
  String? _uploadStatus;

  static const int _maxImages = 4;
  static const int _maxPollOptions = 4;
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
    for (final c in _pollOptionControllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _togglePoll() {
    setState(() {
      _hasPoll = !_hasPoll;
      if (_hasPoll && _pollOptionControllers.isEmpty) {
        _pollOptionControllers.addAll([
          TextEditingController(),
          TextEditingController(),
        ]);
      }
    });
  }

  void _addPollOption() {
    if (_pollOptionControllers.length >= _maxPollOptions) return;
    setState(() {
      _pollOptionControllers.add(TextEditingController());
    });
  }

  void _removePollOption(int index) {
    if (_pollOptionControllers.length <= 2) return;
    setState(() {
      _pollOptionControllers.removeAt(index).dispose();
    });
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

  Future<void> _pickImages() async {
    final remaining = _maxImages - _pendingImages.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Máximo de 4 fotos por post.')),
      );
      return;
    }

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;

      final added = <LocalImagePayload>[];
      for (final file in result.files.take(remaining)) {
        final bytes = file.bytes;
        if (bytes == null || bytes.isEmpty) continue;
        try {
          added.add(
            validateImageBytes(bytes, fileName: file.name),
          );
        } catch (e) {
          if (!mounted) continue;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('$e')));
        }
      }
      if (added.isNotEmpty && mounted) {
        setState(() => _pendingImages.addAll(added));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao selecionar fotos: $e')));
    }
  }

  Future<void> _pickMention() async {
    final profiles = ref
        .read(localEventStoreProvider)
        .searchProfiles('', limit: 80);
    if (profiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nenhum perfil em cache ainda. Navegue pelo Feed ou use Buscar usuários.',
          ),
        ),
      );
      return;
    }

    final picked = await showModalBottomSheet<UserProfileEntity>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _MentionPickerSheet(profiles: profiles),
    );
    if (picked == null || !mounted) return;

    setState(() {
      _mentionedUsers[picked.pubKey.toLowerCase()] = picked;
      final handle = '@${picked.preferredName.replaceAll(' ', '')}';
      final cur = _contentController.text;
      final sep = cur.isEmpty || cur.endsWith(' ') || cur.endsWith('\n')
          ? ''
          : ' ';
      _contentController.text = '$cur$sep$handle ';
      _contentController.selection = TextSelection.collapsed(
        offset: _contentController.text.length,
      );
    });
  }

  Future<void> _publish() async {
    final content = _contentController.text.trim();
    final pollOptions = _hasPoll
        ? _pollOptionControllers
              .map((c) => c.text.trim())
              .where((t) => t.isNotEmpty)
              .toList(growable: false)
        : const <String>[];

    if (_hasPoll && pollOptions.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Preencha pelo menos 2 opções para publicar a enquete.'),
        ),
      );
      return;
    }

    if (content.isEmpty && _pendingImages.isEmpty && widget.quotedPost == null) {
      return;
    }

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

    setState(() {
      _submitting = true;
      _uploadStatus = null;
    });
    try {
      final uploadedMedia = <MediaAsset>[];
      if (_pendingImages.isNotEmpty) {
        final blossom = ref.read(blossomClientProvider);
        final servers = ref.read(appConfigProvider).blossomServers;
        for (var i = 0; i < _pendingImages.length; i++) {
          if (mounted) {
            setState(
              () => _uploadStatus =
                  'Enviando foto ${i + 1}/${_pendingImages.length}...',
            );
          }
          final item = _pendingImages[i];
          final asset = await blossom.uploadMedia(
            bytes: item.bytes,
            mimeType: item.mimeType,
            serverUrls: servers,
            signer: session.signer!,
          );
          uploadedMedia.add(asset);
        }
      }

      if (mounted) setState(() => _uploadStatus = 'Publicando nos relays...');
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
        media: uploadedMedia,
        mentionedPubKeys: _mentionedUsers.keys.toList(growable: false),
        quotedEventId: widget.quotedPost?.id,
        quotedAuthorPubKey: widget.quotedPost?.authorPubKey,
        pollOptions: pollOptions,
        pollEndsAt: pollOptions.length >= 2
            ? DateTime.now().toUtc().add(Duration(hours: _pollDurationHours))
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
      if (mounted) {
        setState(() {
          _submitting = false;
          _uploadStatus = null;
        });
      }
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
              widget.quotedPost != null
                  ? 'Citar publicação (NIP-18)'
                  : 'Novo post na rede NOSTR',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _contentController,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: widget.quotedPost != null
                    ? 'Adicione seu comentário sobre este post...'
                    : _hasPoll
                    ? 'Faça sua pergunta para a comunidade...'
                    : 'Compartilhe o que está lendo, recomendações ou teorias...',
              ),
            ),
            if (widget.quotedPost != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Theme.of(
                      context,
                    ).colorScheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.format_quote_rounded,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Citando ${Nip19Helper.formatShortPubKey(widget.quotedPost!.authorPubKey)}',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.quotedPost!.displayContent,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
            if (_hasPoll) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.38),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.poll_outlined,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Enquete da Comunidade (NIP-88)',
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remover enquete',
                          icon: const Icon(Icons.close, size: 18),
                          visualDensity: VisualDensity.compact,
                          onPressed: _submitting ? null : _togglePoll,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (var i = 0; i < _pollOptionControllers.length; i++) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _pollOptionControllers[i],
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Opção ${i + 1}',
                              ),
                            ),
                          ),
                          if (_pollOptionControllers.length > 2)
                            IconButton(
                              tooltip: 'Remover opção',
                              icon: const Icon(Icons.remove_circle_outline, size: 18),
                              onPressed: _submitting
                                  ? null
                                  : () => _removePollOption(i),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        if (_pollOptionControllers.length < _maxPollOptions)
                          TextButton.icon(
                            onPressed: _submitting ? null : _addPollOption,
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Adicionar opção'),
                          ),
                        const Spacer(),
                        for (final hours in const [24, 72, 168])
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: ChoiceChip(
                              label: Text(
                                hours == 24
                                    ? '24h'
                                    : '${hours ~/ 24}d',
                              ),
                              visualDensity: VisualDensity.compact,
                              selected: _pollDurationHours == hours,
                              onSelected: (_) =>
                                  setState(() => _pollDurationHours = hours),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (_pendingImages.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 86,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _pendingImages.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final img = _pendingImages[idx];
                    return Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            img.bytes,
                            width: 86,
                            height: 86,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: InkWell(
                            onTap: _submitting
                                ? null
                                : () => setState(
                                    () => _pendingImages.removeAt(idx),
                                  ),
                            child: Container(
                              padding: const EdgeInsets.all(2),
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.close,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
            if (_mentionedUsers.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final entry in _mentionedUsers.entries)
                    InputChip(
                      avatar: const Icon(Icons.alternate_email, size: 14),
                      label: Text(entry.value.preferredName),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(
                        () => _mentionedUsers.remove(entry.key),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _submitting ? null : _pickImages,
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: Text(
                    'Fotos (${_pendingImages.length}/$_maxImages)',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _submitting ? null : _pickMention,
                  icon: const Icon(Icons.alternate_email, size: 18),
                  label: const Text('Mencionar'),
                ),
                OutlinedButton.icon(
                  onPressed: _submitting ? null : _togglePoll,
                  icon: Icon(
                    _hasPoll ? Icons.poll_rounded : Icons.poll_outlined,
                    size: 18,
                  ),
                  label: Text(_hasPoll ? 'Enquete ativa' : 'Enquete'),
                ),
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
                    onPressed: _submitting ? null : _pickWork,
                    icon: const Icon(Icons.auto_stories_outlined, size: 18),
                    label: const Text('Vincular obra (opcional)'),
                  ),
              ],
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
                label: Text(_uploadStatus ?? (_submitting ? 'Publicando...' : 'Publicar')),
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

class _MentionPickerSheet extends StatefulWidget {
  final List<UserProfileEntity> profiles;

  const _MentionPickerSheet({required this.profiles});

  @override
  State<_MentionPickerSheet> createState() => _MentionPickerSheetState();
}

class _MentionPickerSheetState extends State<_MentionPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.profiles
        : widget.profiles
              .where(
                (p) =>
                    p.preferredName.toLowerCase().contains(q) ||
                    (p.nip05 ?? '').toLowerCase().contains(q) ||
                    p.pubKey.toLowerCase().contains(q),
              )
              .toList(growable: false);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.55,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Mencionar usuário (@)',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Buscar por nome ou NIP-05...',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: filtered.isEmpty
                    ? const Center(child: Text('Nenhum perfil encontrado.'))
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final profile = filtered[index];
                          return ListTile(
                            leading: CircleAvatar(
                              child: Text(
                                profile.preferredName.isNotEmpty
                                    ? profile.preferredName.characters.first
                                          .toUpperCase()
                                    : '?',
                              ),
                            ),
                            title: Text(
                              profile.preferredName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              profile.nip05 ??
                                  Nip19Helper.formatShortPubKey(profile.pubKey),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.of(context).pop(profile),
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

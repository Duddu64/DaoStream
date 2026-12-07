import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/work_detail_controller.dart';
import '../widgets/blossom_upload_dialog.dart';

/// Formulário para publicar ou editar capítulos (`kind: 35002` — `daostream.chapter.v1`)
/// vinculados a uma [WorkEntity] (`kind: 35001`).
class PublishChapterScreen extends ConsumerStatefulWidget {
  final WorkEntity work;
  final ChapterEntity? existingChapter;

  const PublishChapterScreen({
    super.key,
    required this.work,
    this.existingChapter,
  });

  @override
  ConsumerState<PublishChapterScreen> createState() =>
      _PublishChapterScreenState();
}

class _PublishChapterScreenState extends ConsumerState<PublishChapterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _chapterNumController = TextEditingController(text: '1');
  final _volumeController = TextEditingController();
  final _titleController = TextEditingController();
  final _groupController = TextEditingController();
  final _officialUrlController = TextEditingController();
  final _pageUrlInputController = TextEditingController();
  final _notesController = TextEditingController();

  String _language = 'pt-BR';
  ChapterSourceType _sourceType = ChapterSourceType.creatorOriginal;
  final List<MediaAsset> _pages = <MediaAsset>[];
  bool _hasWarning = false;
  bool _submitting = false;

  static const _languages = ['pt-BR', 'en', 'es', 'ja', 'ko'];

  bool get _isEditing => widget.existingChapter != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingChapter;
    if (existing != null) {
      _chapterNumController.text = existing.chapterNumberRaw;
      _volumeController.text = existing.volume ?? '';
      _titleController.text = existing.title;
      _groupController.text = existing.groupName ?? '';
      _officialUrlController.text = existing.externalUrl ?? '';
      _notesController.text = existing.releaseNotes ?? '';
      _language = existing.language;
      _sourceType = existing.sourceType;
      _pages.addAll(existing.pages);
      _hasWarning =
          existing.spoilerWarning != null &&
          existing.spoilerWarning!.trim().isNotEmpty;
    }
  }

  @override
  void dispose() {
    _chapterNumController.dispose();
    _volumeController.dispose();
    _titleController.dispose();
    _groupController.dispose();
    _officialUrlController.dispose();
    _pageUrlInputController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _addPageUrlsFromInput() {
    final lines = _pageUrlInputController.text
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);

    var added = 0;
    var rejected = 0;
    for (final line in lines) {
      final safe = NostrUrlValidator.sanitizeHttpsUrl(line);
      if (safe != null) {
        _pages.add(MediaAsset(url: safe));
        added++;
      } else {
        rejected++;
      }
    }

    if (added > 0) {
      _pageUrlInputController.clear();
      setState(() {});
    }
    if (rejected > 0 && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$rejected URL(s) ignorada(s): apenas links https:// públicos são aceitos.',
          ),
        ),
      );
    }
  }

  double _parseChapterDouble(String raw) {
    final direct = double.tryParse(raw.replaceAll(',', '.'));
    if (direct != null) return direct;
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(raw);
    return match != null ? (double.tryParse(match.group(1)!) ?? 0.0) : 0.0;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    if (_sourceType != ChapterSourceType.officialLink && _pages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Adicione ao menos uma página (https:// / Blossom) ou selecione "Link Oficial".',
          ),
        ),
      );
      return;
    }

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com uma conta NOSTR na aba Perfil antes de publicar capítulos.',
          ),
        ),
      );
      return;
    }

    final chNumRaw = _chapterNumController.text.trim();
    final vol = _volumeController.text.trim();
    final dTag =
        widget.existingChapter?.coordinate.identifier ??
        '${widget.work.id}:${vol.isEmpty ? 'v0' : 'v$vol'}:c$chNumRaw:$_language';

    final chapter = ChapterEntity(
      id: dTag,
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamChapter,
        pubkey: session.pubKeyHex!,
        identifier: dTag,
      ),
      workCoordinate: widget.work.coordinate,
      publisherPubKey: session.pubKeyHex!,
      volume: vol.isEmpty ? null : vol,
      chapterNumberRaw: chNumRaw,
      chapterNumber: _parseChapterDouble(chNumRaw),
      title: _titleController.text.trim().isEmpty
          ? 'Capítulo $chNumRaw'
          : _titleController.text.trim(),
      language: _language,
      sourceType: _sourceType,
      groupName: _groupController.text.trim().isEmpty
          ? null
          : _groupController.text.trim(),
      externalUrl: NostrUrlValidator.sanitizeHttpsUrl(
        _officialUrlController.text,
      ),
      pages: List.unmodifiable(_pages),
      releaseNotes: _notesController.text.trim().isEmpty
          ? null
          : _notesController.text.trim(),
      spoilerWarning: _hasWarning ? 'Conteúdo sensível' : null,
      publishedAt: DateTime.now().toUtc(),
    );

    setState(() => _submitting = true);
    try {
      final published = await ref.read(workRepositoryProvider).publishChapter(
        chapter: chapter,
        signer: session.signer!,
      );
      ref.invalidate(workChaptersProvider(widget.work.coordinate));
      if (!mounted) return;
      Navigator.of(context).pop(published);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar capítulo: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOfficialOnly = _sourceType == ChapterSourceType.officialLink;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isEditing
              ? 'Editar Cap. ${widget.existingChapter!.chapterNumberRaw} — ${widget.work.title}'
              : 'Novo capítulo — ${widget.work.title}',
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _chapterNumController,
                    decoration: const InputDecoration(
                      labelText: 'Capítulo *',
                      hintText: 'Ex.: 10 ou 10.5',
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Informe o número.'
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _volumeController,
                    decoration: const InputDecoration(
                      labelText: 'Volume (opcional)',
                      hintText: 'Ex.: 1',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Título do capítulo',
                hintText: 'Ex.: O Despertar',
              ),
            ),
            const SizedBox(height: 12),
            Text('Idioma', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: _languages.map((lang) {
                return ChoiceChip(
                  label: Text(lang),
                  selected: _language == lang,
                  onSelected: (_) => setState(() => _language = lang),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Text('Tipo de fonte', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('Criador Original'),
                  selected: _sourceType == ChapterSourceType.creatorOriginal,
                  onSelected: (_) => setState(
                    () => _sourceType = ChapterSourceType.creatorOriginal,
                  ),
                ),
                ChoiceChip(
                  label: const Text('Link Oficial'),
                  selected: _sourceType == ChapterSourceType.officialLink,
                  onSelected: (_) => setState(
                    () => _sourceType = ChapterSourceType.officialLink,
                  ),
                ),
                ChoiceChip(
                  label: const Text('Scanlation'),
                  selected:
                      _sourceType == ChapterSourceType.communityScanlation,
                  onSelected: (_) => setState(
                    () => _sourceType = ChapterSourceType.communityScanlation,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _groupController,
              decoration: const InputDecoration(
                labelText: 'Estúdio / Editora / Grupo (opcional)',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _officialUrlController,
              decoration: InputDecoration(
                labelText: isOfficialOnly
                    ? 'URL oficial do capítulo (https://) *'
                    : 'URL oficial (opcional)',
                hintText: 'https://...',
              ),
              validator: (v) {
                final text = v?.trim() ?? '';
                if (isOfficialOnly && text.isEmpty) {
                  return 'Informe a URL oficial para este tipo de capítulo.';
                }
                if (text.isNotEmpty && !NostrUrlValidator.isSafeHttpsUrl(text)) {
                  return 'Use uma URL https:// pública válida.';
                }
                return null;
              },
            ),
            if (!isOfficialOnly) ...[
              const SizedBox(height: 16),
              Text(
                'Páginas (URLs HTTPS ou Blossom) — ${_pages.length} adicionada(s)',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _pageUrlInputController,
                maxLines: 3,
                decoration: const InputDecoration(
                  hintText:
                      'Cole 1 ou mais URLs https:// (uma por linha) e toque em Adicionar',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final assets = await showDialog<List<MediaAsset>>(
                        context: context,
                        builder: (_) => const BlossomUploadDialog(
                          title: 'Enviar páginas em lote para Blossom',
                          allowMultiple: true,
                        ),
                      );
                      if (assets != null && assets.isNotEmpty && mounted) {
                        setState(() => _pages.addAll(assets));
                      }
                    },
                    icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                    label: const Text('Enviar páginas via Blossom'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _addPageUrlsFromInput,
                    icon: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 18,
                    ),
                    label: const Text('Adicionar página(s)'),
                  ),
                ],
              ),
              if (_pages.isNotEmpty)
                ...List.generate(_pages.length, (idx) {
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 12,
                      child: Text(
                        '${idx + 1}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    title: Text(
                      _pages[idx].url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (idx > 0)
                          IconButton(
                            tooltip: 'Mover para cima',
                            icon: const Icon(Icons.arrow_upward, size: 16),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() {
                                final item = _pages.removeAt(idx);
                                _pages.insert(idx - 1, item);
                              });
                            },
                          ),
                        if (idx < _pages.length - 1)
                          IconButton(
                            tooltip: 'Mover para baixo',
                            icon: const Icon(Icons.arrow_downward, size: 16),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() {
                                final item = _pages.removeAt(idx);
                                _pages.insert(idx + 1, item);
                              });
                            },
                          ),
                        IconButton(
                          tooltip: 'Remover página',
                          icon: const Icon(Icons.close, size: 18),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _pages.removeAt(idx)),
                        ),
                      ],
                    ),
                  );
                }),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _notesController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Notas de lançamento (opcional)',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Marcar aviso de conteúdo sensível (NIP-36)'),
              value: _hasWarning,
              onChanged: (v) => setState(() => _hasWarning = v),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.publish_outlined),
              label: Text(
                _submitting
                    ? 'Publicando...'
                    : (_isEditing ? 'Salvar capítulo' : 'Publicar capítulo'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

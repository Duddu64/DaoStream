import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/genre.dart';
import '../../domain/entities/genre_taxonomy.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/catalog_controller.dart';
import '../controllers/library_controller.dart';
import '../widgets/blossom_upload_dialog.dart';

/// Formulário para criadores e curadores publicarem ou editarem uma obra
/// (`kind: 35001` — `daostream.work.v1`).
class PublishWorkScreen extends ConsumerStatefulWidget {
  final WorkEntity? existingWork;

  const PublishWorkScreen({super.key, this.existingWork});

  @override
  ConsumerState<PublishWorkScreen> createState() => _PublishWorkScreenState();
}

class _PublishWorkScreenState extends ConsumerState<PublishWorkScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _altTitleController = TextEditingController();
  final _authorController = TextEditingController();
  final _summaryController = TextEditingController();
  final _coverUrlController = TextEditingController();
  final _officialLinkController = TextEditingController();
  final _externalIdController = TextEditingController();

  WorkType _workType = WorkType.manhua;
  ReadingDirection _readingDir = ReadingDirection.vertical;
  WorkStatus _status = WorkStatus.ongoing;
  final Set<String> _selectedGenreSlugs = {'action'};
  MediaAsset? _uploadedCoverAsset;
  bool _isNsfw = false;
  bool _submitting = false;

  bool get _isEditing => widget.existingWork != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingWork;
    if (existing != null) {
      _titleController.text = existing.title;
      if (existing.altTitles.isNotEmpty) {
        _altTitleController.text = existing.altTitles.first.title;
      }
      if (existing.authors.isNotEmpty) {
        _authorController.text = existing.authors.first.name;
      }
      _summaryController.text = existing.extendedSynopsis.isNotEmpty
          ? existing.extendedSynopsis
          : existing.summary;
      if (existing.cover != null) {
        _uploadedCoverAsset = existing.cover;
        _coverUrlController.text = existing.cover!.url;
      }
      if (existing.officialLinks.isNotEmpty) {
        _officialLinkController.text = existing.officialLinks.first;
      }
      if (existing.externalIds.isNotEmpty) {
        _externalIdController.text = existing.externalIds.first.toTagValue();
      }
      _workType = existing.workType;
      _readingDir = existing.readingDirection;
      _status = existing.status;
      _selectedGenreSlugs
        ..clear()
        ..addAll(existing.genres.map((g) => g.id));
      _isNsfw = existing.contentRating == ContentRating.nsfw;
    }
  }

  Future<void> _uploadCoverToBlossom() async {
    final asset = await showDialog<MediaAsset>(
      context: context,
      builder: (_) => const BlossomUploadDialog(
        title: 'Enviar capa para Blossom',
      ),
    );
    if (asset == null || !mounted) return;
    setState(() {
      _uploadedCoverAsset = asset;
      _coverUrlController.text = asset.url;
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _altTitleController.dispose();
    _authorController.dispose();
    _summaryController.dispose();
    _coverUrlController.dispose();
    _officialLinkController.dispose();
    _externalIdController.dispose();
    super.dispose();
  }

  String _slugify(String title) {
    final cleaned = title
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    final suffix = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    return cleaned.isEmpty ? 'work-$suffix' : '$cleaned-$suffix';
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com uma conta NOSTR na aba Perfil antes de publicar uma obra.',
          ),
        ),
      );
      return;
    }

    final coverUrl = NostrUrlValidator.sanitizeHttpsUrl(
      _coverUrlController.text,
    );
    final officialLink = NostrUrlValidator.sanitizeHttpsUrl(
      _officialLinkController.text,
    );
    final externalId = ExternalId.tryParse(_externalIdController.text);

    final dTag =
        widget.existingWork?.coordinate.identifier ??
        _slugify(_titleController.text);
    final work = WorkEntity(
      id: dTag,
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: session.pubKeyHex!,
        identifier: dTag,
      ),
      creatorPubKey: session.pubKeyHex!,
      title: _titleController.text.trim(),
      altTitles: _altTitleController.text.trim().isEmpty
          ? const []
          : [AltTitle(title: _altTitleController.text.trim())],
      workType: _workType,
      readingDirection: _readingDir,
      status: _status,
      contentRating: _isNsfw ? ContentRating.nsfw : ContentRating.safe,
      authors: _authorController.text.trim().isEmpty
          ? const []
          : [CreatorCredit(name: _authorController.text.trim())],
      summary: _summaryController.text.trim(),
      extendedSynopsis: _summaryController.text.trim(),
      cover: _uploadedCoverAsset?.url == coverUrl
          ? _uploadedCoverAsset
          : (coverUrl != null ? MediaAsset(url: coverUrl) : null),
      genres: _selectedGenreSlugs
          .map(GenreTaxonomy.toCanonicalGenre)
          .whereType<GenreEntity>()
          .toList(growable: false),
      externalIds: externalId != null ? [externalId] : const [],
      officialLinks: officialLink != null ? [officialLink] : const [],
      contentWarning: _isNsfw ? 'Conteúdo adulto (+18)' : null,
      updatedAt: DateTime.now().toUtc(),
    );

    setState(() => _submitting = true);
    try {
      final published = await ref.read(workRepositoryProvider).publishWork(
        work: work,
        signer: session.signer!,
      );
      ref.read(catalogWorksProvider.notifier).registerLocalWork(published);
      ref.read(libraryControllerProvider.notifier).hydrateWorkMetadata(published);
      if (!mounted) return;
      Navigator.of(context).pop(published);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar obra: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allGenres = GenreTaxonomy.allCanonicalGenres();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isEditing
              ? 'Editar Obra (kind 35001)'
              : 'Publicar Obra (kind 35001)',
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Título principal *',
                hintText: 'Ex.: Solo Leveling',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Informe o título.' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _altTitleController,
              decoration: const InputDecoration(
                labelText: 'Título alternativo (original / romanizado)',
                hintText: 'Ex.: 나 혼자만 레벨업',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _authorController,
              decoration: const InputDecoration(
                labelText: 'Autor / Criador',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _summaryController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Sinopse *',
              ),
              validator: (v) => (v == null || v.trim().length < 10)
                  ? 'Informe uma sinopse com pelo menos 10 caracteres.'
                  : null,
            ),
            const SizedBox(height: 12),
            Text('Tipo de obra', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: WorkType.values.map((t) {
                return ChoiceChip(
                  label: Text(t.name.toUpperCase()),
                  selected: _workType == t,
                  onSelected: (_) {
                    setState(() {
                      _workType = t;
                      _readingDir = t == WorkType.manga
                          ? ReadingDirection.rtl
                          : ReadingDirection.vertical;
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Text('Status', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: WorkStatus.values.map((s) {
                return ChoiceChip(
                  label: Text(s.name),
                  selected: _status == s,
                  onSelected: (_) => setState(() => _status = s),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Text('Gêneros', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: allGenres.take(12).map((genre) {
                final selected = _selectedGenreSlugs.contains(genre.id);
                return FilterChip(
                  label: Text(genre.name),
                  selected: selected,
                  onSelected: (v) {
                    setState(() {
                      if (v) {
                        _selectedGenreSlugs.add(genre.id);
                      } else {
                        _selectedGenreSlugs.remove(genre.id);
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _coverUrlController,
              decoration: const InputDecoration(
                labelText: 'URL da capa (https:// ou Blossom)',
                hintText: 'https://blossom.example.com/<sha256>.webp',
              ),
              validator: (v) {
                if (v == null || v.trim().isEmpty) return null;
                return NostrUrlValidator.isSafeHttpsUrl(v)
                    ? null
                    : 'Use uma URL https:// pública válida.';
              },
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: _uploadCoverToBlossom,
                icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                label: const Text('Enviar capa via Blossom'),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _officialLinkController,
              decoration: const InputDecoration(
                labelText: 'Link oficial (opcional)',
                hintText: 'https://...',
              ),
              validator: (v) {
                if (v == null || v.trim().isEmpty) return null;
                return NostrUrlValidator.isSafeHttpsUrl(v)
                    ? null
                    : 'Use uma URL https:// pública válida.';
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _externalIdController,
              decoration: const InputDecoration(
                labelText: 'ID externo NIP-73 (opcional)',
                hintText: 'Ex.: anilist:105398 ou mal:121496',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Marcar conteúdo sensível / NSFW (NIP-36)'),
              value: _isNsfw,
              onChanged: (v) => setState(() => _isNsfw = v),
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
                    : (_isEditing ? 'Salvar alterações' : 'Publicar obra'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

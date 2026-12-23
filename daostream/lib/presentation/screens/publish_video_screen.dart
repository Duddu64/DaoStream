import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/repositories/video_repository.dart';
import '../../data/services/local_file_reader.dart';
import '../../domain/entities/legal_policy.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/video_feed_controller.dart';
import 'legal_documents_screen.dart';

/// Tela para publicar vídeos curtos (Clipes / Reels `kind: 22`) ou vídeos
/// horizontais / reviews (`kind: 21`) via **NIP-71** + **Blossom** (MP4/WebM
/// até 25 MB, com validação de *magic bytes* e confirmação das Diretrizes).
class PublishVideoScreen extends ConsumerStatefulWidget {
  final WorkEntity? initialWork;

  const PublishVideoScreen({super.key, this.initialWork});

  @override
  ConsumerState<PublishVideoScreen> createState() => _PublishVideoScreenState();
}

class _PublishVideoScreenState extends ConsumerState<PublishVideoScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _directUrlController = TextEditingController();
  final _spoilerController = TextEditingController();

  bool _isShortVertical = true;
  bool _hasSpoiler = false;
  bool _acceptedGuidelines = false;
  bool _submitting = false;
  String? _uploadStatus;

  LocalVideoPayload? _selectedVideo;
  LocalImagePayload? _selectedPoster;
  WorkEntity? _selectedWork;
  final Set<String> _selectedTags = {'daostream', 'anime'};

  static const _suggestedTags = [
    'daostream',
    'anime',
    'manga',
    'manhwa',
    'manhua',
    'amv',
    'review',
    'edit',
  ];

  @override
  void initState() {
    super.initState();
    _selectedWork = widget.initialWork;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _directUrlController.dispose();
    _spoilerController.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível ler os bytes do vídeo selecionado.',
            ),
          ),
        );
        return;
      }

      final validated = validateVideoBytes(bytes, fileName: file.name);
      setState(() {
        _selectedVideo = validated;
        _directUrlController.clear();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _pickPoster() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) return;

      final validated = validateImageBytes(bytes, fileName: file.name);
      setState(() => _selectedPoster = validated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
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
    return byKey.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  Future<void> _pickWork() async {
    final works = _collectAvailableWorks();
    if (works.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nenhuma obra em cache ainda. Abra o catálogo Explorar primeiro.',
          ),
        ),
      );
      return;
    }
    final picked = await showModalBottomSheet<WorkEntity>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView.builder(
        itemCount: works.length,
        itemBuilder: (_, i) {
          final w = works[i];
          return ListTile(
            leading: const Icon(Icons.auto_stories_outlined),
            title: Text(w.title),
            subtitle: Text(w.workType.name.toUpperCase()),
            onTap: () => Navigator.of(ctx).pop(w),
          );
        },
      ),
    );
    if (picked != null && mounted) {
      setState(() => _selectedWork = picked);
    }
  }

  Future<void> _publish() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (!_acceptedGuidelines) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Confirme as Diretrizes da Comunidade e Direitos Autorais antes de publicar.',
          ),
        ),
      );
      return;
    }

    final directUrl = NostrUrlValidator.sanitizeHttpsUrl(
      _directUrlController.text.trim(),
    );
    if (_selectedVideo == null && directUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Selecione um vídeo MP4/WebM (até 25 MB) ou informe uma URL HTTPS válida.',
          ),
        ),
      );
      return;
    }

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Conecte sua identidade NOSTR na aba Perfil antes de publicar vídeos.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _submitting = true;
      _uploadStatus = 'Preparando envio...';
    });

    try {
      final config = ref.read(appConfigProvider);
      final blossom = ref.read(blossomClientProvider);
      final signer = session.signer!;

      String? posterUrl;
      if (_selectedPoster != null) {
        setState(() => _uploadStatus = 'Enviando capa para Blossom...');
        final uploadedPoster = await blossom.uploadMedia(
          bytes: _selectedPoster!.bytes,
          mimeType: _selectedPoster!.mimeType,
          serverUrls: config.blossomServers,
          signer: signer,
          mirrorToAllServers: false,
        );
        posterUrl = uploadedPoster.url;
      }

      String finalVideoUrl;
      String mimeType = 'video/mp4';
      String? sha256;
      List<String> fallbacks = const [];

      if (_selectedVideo != null) {
        setState(
          () => _uploadStatus =
              'Enviando vídeo (${_selectedVideo!.sizeMb.toStringAsFixed(1)} MB) para Blossom...',
        );
        final uploadedVideo = await blossom.uploadMedia(
          bytes: _selectedVideo!.bytes,
          mimeType: _selectedVideo!.mimeType,
          serverUrls: config.blossomServers,
          signer: signer,
          mirrorToAllServers: false,
          timeoutOverride: const Duration(seconds: 120),
        );
        finalVideoUrl = uploadedVideo.url;
        mimeType = uploadedVideo.mimeType ?? _selectedVideo!.mimeType;
        sha256 = uploadedVideo.sha256;
        fallbacks = uploadedVideo.fallbackUrls;
      } else {
        finalVideoUrl = directUrl!;
        if (finalVideoUrl.toLowerCase().contains('.webm')) {
          mimeType = 'video/webm';
        }
      }

      setState(() => _uploadStatus = 'Assinando e publicando evento NIP-71...');
      final published = await ref
          .read(videoRepositoryProvider)
          .publishVideo(
            title: _titleController.text.trim(),
            description: _descController.text.trim(),
            videoUrl: finalVideoUrl,
            mimeType: mimeType,
            signer: signer,
            isShortVertical: _isShortVertical,
            sha256: sha256,
            posterUrl: posterUrl,
            fallbackUrls: fallbacks,
            hashtags: _selectedTags.toList(growable: false),
            referencedWork: _selectedWork?.coordinate,
            spoilerWarning: _hasSpoiler
                ? (_spoilerController.text.trim().isEmpty
                      ? 'Spoiler / Conteúdo sensível'
                      : _spoilerController.text.trim())
                : null,
          );

      ref.read(videoFeedProvider.notifier).registerPublishedVideo(published);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Vídeo "${published.title}" publicado via NIP-71 (kind: ${published.kind})!',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar vídeo: $e')),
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Publicar Vídeo / Clipe')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Formato (NIP-71)',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.smartphone_outlined, size: 16),
                      label: Text('Clipe / Reels (kind: 22)'),
                    ),
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.ondemand_video_outlined, size: 16),
                      label: Text('Vídeo / Review (kind: 21)'),
                    ),
                  ],
                  selected: {_isShortVertical},
                  onSelectionChanged: (s) =>
                      setState(() => _isShortVertical = s.first),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.video_file_outlined, color: cs.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _selectedVideo == null
                                    ? 'Arquivo de vídeo (MP4 H.264 ou WebM • máx. 25 MB)'
                                    : '${_selectedVideo!.fileName} (${_selectedVideo!.sizeMb.toStringAsFixed(1)} MB • ${_selectedVideo!.mimeType})',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _submitting ? null : _pickVideo,
                              icon: const Icon(Icons.upload_file_outlined),
                              label: Text(
                                _selectedVideo == null
                                    ? 'Selecionar vídeo'
                                    : 'Trocar vídeo',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _submitting ? null : _pickPoster,
                              icon: const Icon(Icons.image_outlined),
                              label: Text(
                                _selectedPoster == null
                                    ? 'Capa opcional'
                                    : 'Capa: ${_selectedPoster!.fileName}',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _directUrlController,
                          enabled: !_submitting && _selectedVideo == null,
                          decoration: const InputDecoration(
                            labelText: 'Ou URL HTTPS direta do vídeo (opcional)',
                            hintText: 'https://blossom.primal.net/...mp4',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _titleController,
                  enabled: !_submitting,
                  decoration: const InputDecoration(
                    labelText: 'Título do clipe / vídeo *',
                    hintText: 'Ex.: Melhor cena do arco de Murim!',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      (v == null || v.trim().length < 2)
                          ? 'Informe um título com pelo menos 2 caracteres.'
                          : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _descController,
                  enabled: !_submitting,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Legenda / descrição',
                    hintText: 'Conte sobre o clipe, episódio ou review...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Hashtags',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: _suggestedTags.map((tag) {
                    final selected = _selectedTags.contains(tag);
                    return FilterChip(
                      label: Text('#$tag'),
                      selected: selected,
                      onSelected: _submitting
                          ? null
                          : (v) {
                              setState(() {
                                if (v) {
                                  _selectedTags.add(tag);
                                } else if (_selectedTags.length > 1) {
                                  _selectedTags.remove(tag);
                                }
                              });
                            },
                    );
                  }).toList(growable: false),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _submitting ? null : _pickWork,
                      icon: const Icon(Icons.auto_stories_outlined, size: 18),
                      label: Text(
                        _selectedWork == null
                            ? 'Vincular a uma obra (opcional)'
                            : 'Obra: ${_selectedWork!.title}',
                      ),
                    ),
                    if (_selectedWork != null)
                      IconButton(
                        tooltip: 'Remover vínculo',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => setState(() => _selectedWork = null),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Marcar como Spoiler / Conteúdo sensível (NIP-36)'),
                  value: _hasSpoiler,
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() => _hasSpoiler = v),
                ),
                if (_hasSpoiler)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextFormField(
                      controller: _spoilerController,
                      enabled: !_submitting,
                      decoration: const InputDecoration(
                        labelText: 'Aviso de spoiler / conteúdo',
                        hintText: 'Ex.: Spoiler do capítulo 120',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                const Divider(height: 20),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _acceptedGuidelines,
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() => _acceptedGuidelines = v ?? false),
                  title: const Text(
                    'Confirmo que este vídeo segue as Diretrizes da Comunidade e não viola direitos autorais.',
                  ),
                  subtitle: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const LegalDocumentsScreen(
                              initialTab: LegalDocumentType.communityGuidelines,
                            ),
                          ),
                        );
                      },
                      child: const Text('Ler Diretrizes & Vídeos'),
                    ),
                  ),
                ),
                if (_uploadStatus != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_uploadStatus!)),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _submitting ? null : _publish,
                  icon: const Icon(Icons.publish_rounded),
                  label: Text(
                    _submitting ? 'Publicando...' : 'Publicar vídeo (NIP-71)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

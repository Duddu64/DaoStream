import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../data/services/local_file_reader.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';

typedef ImageBatchPickerFn =
    Future<List<LocalImagePayload>> Function({required bool allowMultiple});

/// Modal para enviar uma ou várias imagens locais para servidores **Blossom**
/// (BUD-01/02, assinado com `kind: 24242`), retornando:
/// - [MediaAsset] quando [allowMultiple] é `false`;
/// - `List<MediaAsset>` quando [allowMultiple] é `true`.
class BlossomUploadDialog extends ConsumerStatefulWidget {
  final String title;
  final bool allowMultiple;
  final Future<LocalImagePayload> Function(String path)? fileReader;
  final ImageBatchPickerFn? imagePicker;

  const BlossomUploadDialog({
    super.key,
    this.title = 'Upload de imagem para Blossom',
    this.allowMultiple = false,
    this.fileReader,
    this.imagePicker,
  });

  @override
  ConsumerState<BlossomUploadDialog> createState() =>
      _BlossomUploadDialogState();
}

class _BlossomUploadDialogState extends ConsumerState<BlossomUploadDialog> {
  final _pathController = TextEditingController();
  final List<LocalImagePayload> _pickedImages = <LocalImagePayload>[];
  bool _uploading = false;
  int _uploadedCount = 0;
  int _totalToUpload = 0;
  String? _statusMessage;
  String? _error;

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  /// Ordenação natural de nomes de arquivo (ex.: `p2.png` antes de `p10.png`).
  static int _naturalCompare(String a, String b) {
    final tokenRegex = RegExp(r'(\d+|\D+)');
    final partsA = tokenRegex
        .allMatches(a.toLowerCase())
        .map((m) => m.group(0)!)
        .toList();
    final partsB = tokenRegex
        .allMatches(b.toLowerCase())
        .map((m) => m.group(0)!)
        .toList();
    final minLen = partsA.length < partsB.length ? partsA.length : partsB.length;
    for (var i = 0; i < minLen; i++) {
      final numA = int.tryParse(partsA[i]);
      final numB = int.tryParse(partsB[i]);
      final cmp = (numA != null && numB != null)
          ? numA.compareTo(numB)
          : partsA[i].compareTo(partsB[i]);
      if (cmp != 0) return cmp;
    }
    return partsA.length.compareTo(partsB.length);
  }

  Future<List<LocalImagePayload>> _defaultPickImages({
    required bool allowMultiple,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: allowMultiple,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return const [];

    final payloads = <LocalImagePayload>[];
    for (final file in result.files) {
      if (file.bytes != null) {
        payloads.add(validateImageBytes(file.bytes!, fileName: file.name));
      } else if (file.path != null && file.path!.isNotEmpty) {
        final reader = widget.fileReader ?? readLocalImageFile;
        payloads.add(await reader(file.path!));
      }
    }
    return payloads;
  }

  Future<void> _pickFiles() async {
    if (_uploading) return;
    setState(() => _error = null);
    try {
      final picker = widget.imagePicker ?? _defaultPickImages;
      final selected = await picker(allowMultiple: widget.allowMultiple);
      if (!mounted || selected.isEmpty) return;

      final sorted = List<LocalImagePayload>.of(selected)
        ..sort((a, b) => _naturalCompare(a.fileName, b.fileName));

      setState(() {
        if (!widget.allowMultiple) {
          _pickedImages
            ..clear()
            ..add(sorted.first);
        } else {
          _pickedImages.addAll(sorted);
        }
        _statusMessage = '${_pickedImages.length} imagem(ns) pronta(s) para envio.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  Future<void> _upload() async {
    final manualPath = _pathController.text.trim();
    if (_pickedImages.isEmpty && manualPath.isEmpty) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      setState(
        () => _error =
            'Conecte uma conta NOSTR na aba Perfil antes de enviar mídia ao Blossom.',
      );
      return;
    }

    setState(() {
      _uploading = true;
      _error = null;
      _uploadedCount = 0;
      _statusMessage = 'Validando magic bytes e calculando SHA-256...';
    });

    try {
      final queue = <LocalImagePayload>[..._pickedImages];
      if (manualPath.isNotEmpty) {
        final reader = widget.fileReader ?? readLocalImageFile;
        final manualImg = await reader(manualPath);
        queue.add(manualImg);
      }

      if (!mounted) return;
      final servers = ref.read(appConfigProvider).blossomServers;
      final blossomClient = ref.read(blossomClientProvider);
      final uploadedAssets = <MediaAsset>[];

      setState(() => _totalToUpload = queue.length);

      for (var i = 0; i < queue.length; i++) {
        final image = queue[i];
        if (!mounted) return;
        setState(() {
          _uploadedCount = i;
          _statusMessage =
              'Enviando ${i + 1}/${queue.length}: ${image.fileName} (${image.mimeType}, ${(image.bytes.length / 1024).toStringAsFixed(1)} KB)...';
        });

        final asset = await blossomClient.uploadMedia(
          bytes: image.bytes,
          mimeType: image.mimeType,
          serverUrls: servers,
          signer: session.signer!,
        );
        uploadedAssets.add(asset);
      }

      if (!mounted) return;
      if (widget.allowMultiple) {
        Navigator.of(context).pop(uploadedAssets);
      } else {
        Navigator.of(context).pop(uploadedAssets.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _statusMessage = null;
      });
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(appConfigProvider).blossomServers;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Servidores destino (${servers.length}): ${servers.join(', ')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  onPressed: _uploading ? null : _pickFiles,
                  icon: Icon(
                    widget.allowMultiple
                        ? Icons.photo_library_outlined
                        : Icons.image_search_outlined,
                    size: 18,
                  ),
                  label: Text(
                    widget.allowMultiple
                        ? 'Selecionar imagens em lote'
                        : 'Selecionar imagem do dispositivo',
                  ),
                ),
              ),
              if (_pickedImages.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Selecionadas (${_pickedImages.length}):',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 4),
                ...List.generate(_pickedImages.length, (idx) {
                  final img = _pickedImages[idx];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 11,
                      child: Text(
                        '${idx + 1}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                    title: Text(
                      img.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${img.mimeType} • ${(img.bytes.length / 1024).toStringAsFixed(1)} KB',
                    ),
                    trailing: _uploading
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () =>
                                setState(() => _pickedImages.removeAt(idx)),
                          ),
                  );
                }),
              ],
              if (isLocalFileUploadSupported) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _pathController,
                  decoration: const InputDecoration(
                    labelText: 'Ou informe o caminho do arquivo local',
                    hintText:
                        r'Ex.: C:\imagens\capa.webp ou /sdcard/Download/p1.png',
                  ),
                  enabled: !_uploading,
                  onChanged: (_) => setState(() {}),
                ),
              ],
              if (_uploading && _totalToUpload > 1) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: _uploadedCount / _totalToUpload,
                ),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _statusMessage!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _uploading ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _uploading ? null : _upload,
          icon: _uploading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.cloud_upload_outlined, size: 16),
          label: Text(
            _uploading
                ? 'Enviando...'
                : (_pickedImages.length > 1
                      ? 'Enviar ${_pickedImages.length} via Blossom'
                      : 'Enviar via Blossom'),
          ),
        ),
      ],
    );
  }
}

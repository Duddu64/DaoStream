import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../data/services/local_file_reader.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';

/// Modal para enviar uma imagem local diretamente para os servidores **Blossom**
/// (BUD-01/02, assinado com `kind: 24242`), retornando um [MediaAsset] com SHA-256 `x`.
class BlossomUploadDialog extends ConsumerStatefulWidget {
  final String title;
  final Future<LocalImagePayload> Function(String path)? fileReader;

  const BlossomUploadDialog({
    super.key,
    this.title = 'Upload de imagem para Blossom',
    this.fileReader,
  });

  @override
  ConsumerState<BlossomUploadDialog> createState() =>
      _BlossomUploadDialogState();
}

class _BlossomUploadDialogState extends ConsumerState<BlossomUploadDialog> {
  final _pathController = TextEditingController();
  bool _uploading = false;
  String? _statusMessage;
  String? _error;

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  Future<void> _upload() async {
    final path = _pathController.text.trim();
    if (path.isEmpty) return;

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
      _statusMessage = 'Validando magic bytes e calculando SHA-256...';
    });

    try {
      final reader = widget.fileReader ?? readLocalImageFile;
      final image = await reader(path);
      if (!mounted) return;

      final servers = ref.read(appConfigProvider).blossomServers;
      setState(
        () => _statusMessage =
            'Enviando ${image.fileName} (${image.mimeType}, ${(image.bytes.length / 1024).toStringAsFixed(1)} KB)...',
      );

      final asset = await ref.read(blossomClientProvider).uploadMedia(
        bytes: image.bytes,
        mimeType: image.mimeType,
        serverUrls: servers,
        signer: session.signer!,
      );

      if (!mounted) return;
      Navigator.of(context).pop(asset);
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
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Servidores destino (${servers.length}): ${servers.join(', ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pathController,
              decoration: const InputDecoration(
                labelText: 'Caminho do arquivo de imagem local',
                hintText: r'Ex.: C:\imagens\capa.webp ou /sdcard/Download/p1.png',
              ),
              enabled: !_uploading,
            ),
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
          label: Text(_uploading ? 'Enviando...' : 'Enviar via Blossom'),
        ),
      ],
    );
  }
}

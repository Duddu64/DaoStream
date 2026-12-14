import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/performance/image_memory_tuning.dart';
import '../../../core/providers/network.dart';
import '../../../data/services/offline_chapter_storage.dart';
import '../../../domain/entities/work.dart';

/// Renderizador resiliente de página do leitor com suporte a arquivos locais
/// offline (`MediaAsset.localFilePath`) e fallback automático entre mirrors Blossom/MangaDex.
class ReaderPageImage extends ConsumerStatefulWidget {
  final MediaAsset asset;
  final int pageNumber;
  final BoxFit fit;

  const ReaderPageImage({
    super.key,
    required this.asset,
    required this.pageNumber,
    this.fit = BoxFit.fitWidth,
  });

  @override
  ConsumerState<ReaderPageImage> createState() => _ReaderPageImageState();
}

class _ReaderPageImageState extends ConsumerState<ReaderPageImage> {
  int _candidateIndex = 0;

  @override
  Widget build(BuildContext context) {
    final config = ref.read(appConfigProvider);
    final aspect = widget.asset.aspectRatio ?? 0.68;
    final cacheWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: config.maxDecodedImageWidthPx,
    );

    if (widget.asset.isLocalFile) {
      final localProvider = buildOfflinePageImageProvider(
        widget.asset.localFilePath!,
        cacheWidth: cacheWidth,
      );
      if (localProvider != null) {
        return Image(
          image: localProvider,
          fit: widget.fit,
          width: double.infinity,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => AspectRatio(
            aspectRatio: aspect,
            child: Container(
              color: const Color(0xFF1A1A22),
              alignment: Alignment.center,
              child: Text(
                'Arquivo offline ausente (pág. ${widget.pageNumber})',
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ),
        );
      }
    }

    final candidates = ref
        .read(blossomClientProvider)
        .resolveCandidateUrls(
          widget.asset,
          extraBlossomServers: config.blossomServers,
        );

    if (candidates.isEmpty || _candidateIndex >= candidates.length) {
      return AspectRatio(
        aspectRatio: aspect,
        child: Container(
          color: const Color(0xFF1A1A22),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_outlined, color: Colors.white70),
              const SizedBox(height: 8),
              Text(
                'Falha ao carregar página ${widget.pageNumber}',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => setState(() => _candidateIndex = 0),
                child: const Text('Tentar novamente'),
              ),
            ],
          ),
        ),
      );
    }

    final url = candidates[_candidateIndex];
    return Image.network(
      url,
      fit: widget.fit,
      width: double.infinity,
      cacheWidth: cacheWidth,
      filterQuality: FilterQuality.medium,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return AspectRatio(
          aspectRatio: aspect,
          child: Container(
            color: const Color(0xFF111116),
            alignment: Alignment.center,
            child: CircularProgressIndicator(
              value: progress.expectedTotalBytes != null
                  ? progress.cumulativeBytesLoaded /
                        progress.expectedTotalBytes!
                  : null,
            ),
          ),
        );
      },
      errorBuilder: (_, _, _) {
        if (_candidateIndex + 1 < candidates.length) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _candidateIndex++);
          });
        }
        return AspectRatio(
          aspectRatio: aspect,
          child: Container(
            color: const Color(0xFF1A1A22),
            alignment: Alignment.center,
            child: Text(
              'Tentando mirror alternativo (pág. ${widget.pageNumber})...',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        );
      },
    );
  }
}

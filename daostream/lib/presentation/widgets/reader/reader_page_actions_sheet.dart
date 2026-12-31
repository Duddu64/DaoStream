import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/providers/network.dart';
import '../../../core/routing/daostream_deep_link.dart';
import '../../../data/services/device_hardware_service.dart';
import '../../../data/services/offline_chapter_storage.dart';
import '../../../domain/entities/chapter.dart';
import '../../../domain/entities/work.dart';

/// Menu rápido exibido ao pressionar e segurar uma página no [ReaderScreen]:
/// permite salvar a página na galeria (`Pictures/DaoStream`), compartilhar
/// via Share Sheet nativo, copiar o link da obra ou abrir os comentários NIP-22.
Future<void> showReaderPageActionsSheet({
  required BuildContext context,
  required WidgetRef ref,
  required WorkEntity work,
  required ChapterEntity chapter,
  required MediaAsset pageAsset,
  required int pageNumber,
  required VoidCallback onOpenComments,
  bool isPageBookmarked = false,
  VoidCallback? onToggleBookmark,
  VoidCallback? onOpenBookmarksList,
}) async {
  final daoWorkLink = DaoStreamDeepLink.buildWorkUri(work.coordinate);
  final candidates = ref
      .read(blossomClientProvider)
      .resolveCandidateUrls(
        pageAsset,
        extraBlossomServers: ref.read(appConfigProvider).blossomServers,
      );
  final primaryUrl = candidates.isNotEmpty ? candidates.first : pageAsset.url;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${work.title} • Cap. ${chapter.chapterNumberRaw} • Pág. $pageNumber',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              if (onToggleBookmark != null)
                ListTile(
                  leading: Icon(
                    isPageBookmarked
                        ? Icons.bookmark_remove_outlined
                        : Icons.bookmark_add_outlined,
                  ),
                  title: Text(
                    isPageBookmarked
                        ? 'Remover marcador desta página'
                        : 'Favoritar esta página',
                  ),
                  subtitle: const Text(
                    'Salva a cena para revisitar rapidamente',
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onToggleBookmark();
                  },
                ),
              if (onOpenBookmarksList != null)
                ListTile(
                  leading: const Icon(Icons.bookmarks_outlined),
                  title: const Text('Ver páginas marcadas da obra'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onOpenBookmarksList();
                  },
                ),
              ListTile(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: const Text('Salvar página na galeria'),
                subtitle: const Text('Salva em Imagens/DaoStream no celular'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _savePageToGallery(
                    context: context,
                    ref: ref,
                    work: work,
                    chapter: chapter,
                    pageAsset: pageAsset,
                    pageNumber: pageNumber,
                    candidates: candidates,
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('Compartilhar página'),
                subtitle: const Text('Enviar referência da obra e imagem'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final text = StringBuffer()
                    ..writeln(
                      '${work.title} — Cap. ${chapter.chapterNumberRaw}, Pág. $pageNumber no DaoStream',
                    )
                    ..writeln(daoWorkLink);
                  if (primaryUrl.startsWith('https://')) {
                    text.write(primaryUrl);
                  }
                  final openedNative = await ref
                      .read(deviceHardwareServiceProvider)
                      .shareText(
                        text: text.toString().trim(),
                        subject:
                            '${work.title} Cap. ${chapter.chapterNumberRaw}',
                      );
                  if (!openedNative && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Link da página copiado para compartilhar!'),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.link_rounded),
                title: const Text('Copiar link da obra'),
                subtitle: Text(
                  daoWorkLink,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await Clipboard.setData(ClipboardData(text: daoWorkLink));
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Link da obra copiado!')),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: const Text('Discussão do capítulo (NIP-22)'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onOpenComments();
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> _savePageToGallery({
  required BuildContext context,
  required WidgetRef ref,
  required WorkEntity work,
  required ChapterEntity chapter,
  required MediaAsset pageAsset,
  required int pageNumber,
  required List<String> candidates,
}) async {
  Uint8List? bytes;
  var mimeType = pageAsset.mimeType ?? 'image/jpeg';

  if (pageAsset.isLocalFile) {
    bytes = await readOfflinePageBytes(pageAsset.localFilePath!);
  }

  if (bytes == null || bytes.isEmpty) {
    for (final url in candidates) {
      final uri = Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https') continue;
      try {
        final response = await http
            .get(uri)
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          bytes = response.bodyBytes;
          final headerMime = response.headers['content-type']?.split(';').first;
          if (headerMime != null && headerMime.startsWith('image/')) {
            mimeType = headerMime;
          }
          break;
        }
      } catch (_) {
        // Tenta próximo mirror.
      }
    }
  }

  if (!context.mounted) return;
  if (bytes == null || bytes.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Não foi possível baixar os dados da página.'),
      ),
    );
    return;
  }

  final ext = switch (mimeType.toLowerCase()) {
    'image/png' => 'png',
    'image/webp' => 'webp',
    'image/gif' => 'gif',
    _ => 'jpg',
  };
  final safeWork = work.coordinate.identifier.replaceAll(
    RegExp(r'[^a-zA-Z0-9_-]'),
    '_',
  );
  final safeChap = chapter.chapterNumberRaw.replaceAll(
    RegExp(r'[^a-zA-Z0-9._-]'),
    '_',
  );
  final fileName = 'daostream_${safeWork}_c${safeChap}_p$pageNumber.$ext';

  final saved = await ref
      .read(deviceHardwareServiceProvider)
      .saveImageToGallery(
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
      );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        saved
            ? 'Página $pageNumber salva em Imagens/DaoStream!'
            : 'Salvar na galeria está disponível no app Android.',
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr/qr.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/services/device_hardware_service.dart';
import '../../domain/entities/work.dart';
import '../routing/deep_link_navigator.dart';

/// Renderizador puro-Dart de QR Code (ISO/IEC 18004 via `package:qr`)
/// com zona silenciosa garantida e alto contraste para leitura instantânea.
class DaoQrCodeView extends StatelessWidget {
  final String data;
  final double size;
  final Color moduleColor;
  final Color backgroundColor;
  final bool showCenterMark;

  const DaoQrCodeView({
    super.key,
    required this.data,
    this.size = 220,
    this.moduleColor = const Color(0xFF0E1117),
    this.backgroundColor = Colors.white,
    this.showCenterMark = true,
  });

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode.fromData(
      data: data,
      errorCorrectLevel: showCenterMark
          ? QrErrorCorrectLevel.H
          : QrErrorCorrectLevel.M,
    );
    final qrImage = QrImage(qrCode);

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _DaoQrPainter(
                qrImage: qrImage,
                moduleColor: moduleColor,
                backgroundColor: backgroundColor,
              ),
            ),
          ),
          if (showCenterMark)
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: moduleColor.withValues(alpha: 0.12),
                  width: 1.5,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.auto_stories_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
        ],
      ),
    );
  }
}

class _DaoQrPainter extends CustomPainter {
  final QrImage qrImage;
  final Color moduleColor;
  final Color backgroundColor;

  const _DaoQrPainter({
    required this.qrImage,
    required this.moduleColor,
    required this.backgroundColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = backgroundColor;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final count = qrImage.moduleCount;
    if (count <= 0) return;

    // Quiet zone de 2 módulos internos + padding externo do container (>= 4 módulos reais).
    const quietModules = 2;
    final totalModules = count + quietModules * 2;
    final moduleSize = size.shortestSide / totalModules;
    final offsetX = (size.width - moduleSize * totalModules) / 2;
    final offsetY = (size.height - moduleSize * totalModules) / 2;

    final paint = Paint()
      ..color = moduleColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    final radius = Radius.circular(moduleSize * 0.22);

    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (!qrImage.isDark(row, col)) continue;
        final rect = Rect.fromLTWH(
          offsetX + (col + quietModules) * moduleSize,
          offsetY + (row + quietModules) * moduleSize,
          moduleSize + 0.25,
          moduleSize + 0.25,
        );
        canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DaoQrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage ||
      oldDelegate.moduleColor != moduleColor ||
      oldDelegate.backgroundColor != backgroundColor;
}

/// Abre o modal com QR Code compartilhável de um **Perfil NOSTR/DaoStream**.
Future<void> showProfileQrSheet(
  BuildContext context,
  WidgetRef ref, {
  required String pubKeyHex,
  required String displayName,
  String? pictureUrl,
  bool isOwnProfile = false,
}) async {
  final daoLink = DaoStreamDeepLink.buildProfileUri(pubKeyHex);
  final nostrLink = DaoStreamDeepLink.buildProfileNostrUri(pubKeyHex);
  final shortKey = Nip19Helper.formatShortPubKey(pubKeyHex);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ShareQrSheetContent(
      title: displayName,
      subtitle: shortKey,
      daoUri: daoLink,
      nostrUri: nostrLink,
      shareSubject: 'Perfil de $displayName no DaoStream',
      shareIntro: '$displayName no DaoStream',
      leadingAvatarUrl: pictureUrl,
      fallbackIcon: Icons.person_rounded,
      showOpenLinkAction: isOwnProfile,
      parentContext: context,
      ref: ref,
    ),
  );
}

/// Abre o modal com QR Code compartilhável de uma **Obra (`kind: 35001`)**.
Future<void> showWorkQrSheet(
  BuildContext context,
  WidgetRef ref, {
  required WorkEntity work,
}) async {
  final daoLink = DaoStreamDeepLink.buildWorkUri(work.coordinate);
  final nostrLink = DaoStreamDeepLink.buildWorkNostrUri(work.coordinate);

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ShareQrSheetContent(
      title: work.title,
      subtitle: '${work.workType.name.toUpperCase()} • ${work.status.name}',
      daoUri: daoLink,
      nostrUri: nostrLink,
      shareSubject: work.title,
      shareIntro: '${work.title} (${work.workType.name.toUpperCase()}) no DaoStream',
      leadingAvatarUrl: work.coverUrl,
      fallbackIcon: Icons.menu_book_rounded,
      showOpenLinkAction: false,
      parentContext: context,
      ref: ref,
    ),
  );
}

/// Modal prático para abrir qualquer link `daostream://`, `nostr:` ou entidade NIP-19
/// (útil após ler um QR Code pela câmera do celular ou receber código colado).
Future<void> showOpenDeepLinkSheet(BuildContext context, WidgetRef ref) async {
  final raw = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _OpenDeepLinkSheetContent(),
  );
  if (raw != null && raw.trim().isNotEmpty && context.mounted) {
    await handleDaoStreamDeepLink(context, ref, raw.trim());
  }
}

class _OpenDeepLinkSheetContent extends StatefulWidget {
  const _OpenDeepLinkSheetContent();

  @override
  State<_OpenDeepLinkSheetContent> createState() =>
      _OpenDeepLinkSheetContentState();
}

class _OpenDeepLinkSheetContentState extends State<_OpenDeepLinkSheetContent> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) return;
    Navigator.of(context).pop(raw);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Abrir link ou código NOSTR',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Cole um link daostream://, nostr:, npub1..., naddr1..., note1... ou nevent1...',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'daostream://work/... ou nostr:npub1...',
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: IconButton(
                tooltip: 'Colar da área de transferência',
                icon: const Icon(Icons.content_paste_rounded),
                onPressed: () async {
                  final clip = await Clipboard.getData(Clipboard.kTextPlain);
                  if (!mounted) return;
                  if (clip?.text != null) {
                    _controller.text = clip!.text!.trim();
                  }
                },
              ),
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _submit,
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Abrir no DaoStream'),
          ),
        ],
      ),
    );
  }
}

enum _QrFormatMode { daostream, nostr }

class _ShareQrSheetContent extends StatefulWidget {
  final String title;
  final String subtitle;
  final String daoUri;
  final String nostrUri;
  final String shareSubject;
  final String shareIntro;
  final String? leadingAvatarUrl;
  final IconData fallbackIcon;
  final bool showOpenLinkAction;
  final BuildContext parentContext;
  final WidgetRef ref;

  const _ShareQrSheetContent({
    required this.title,
    required this.subtitle,
    required this.daoUri,
    required this.nostrUri,
    required this.shareSubject,
    required this.shareIntro,
    required this.leadingAvatarUrl,
    required this.fallbackIcon,
    required this.showOpenLinkAction,
    required this.parentContext,
    required this.ref,
  });

  @override
  State<_ShareQrSheetContent> createState() => _ShareQrSheetContentState();
}

class _ShareQrSheetContentState extends State<_ShareQrSheetContent> {
  _QrFormatMode _mode = _QrFormatMode.daostream;

  String get _activePayload =>
      _mode == _QrFormatMode.daostream ? widget.daoUri : widget.nostrUri;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final safeImage = NostrUrlValidator.sanitizeHttpsUrl(
      widget.leadingAvatarUrl,
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: cs.primaryContainer,
                  backgroundImage: safeImage != null
                      ? ResizeImage.resizeIfNeeded(
                          128,
                          null,
                          NetworkImage(safeImage),
                        )
                      : null,
                  child: safeImage == null
                      ? Icon(widget.fallbackIcon, color: cs.primary)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SegmentedButton<_QrFormatMode>(
              segments: const [
                ButtonSegment<_QrFormatMode>(
                  value: _QrFormatMode.daostream,
                  icon: Icon(Icons.bolt_rounded, size: 16),
                  label: Text('Link DaoStream'),
                ),
                ButtonSegment<_QrFormatMode>(
                  value: _QrFormatMode.nostr,
                  icon: Icon(Icons.hub_outlined, size: 16),
                  label: Text('NOSTR NIP-19'),
                ),
              ],
              selected: <_QrFormatMode>{_mode},
              onSelectionChanged: (next) {
                if (next.isNotEmpty) {
                  setState(() => _mode = next.first);
                }
              },
            ),
            const SizedBox(height: 18),
            DaoQrCodeView(data: _activePayload, size: 224),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                _activePayload,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontFamily: 'monospace',
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: _activePayload),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Link copiado para a área de transferência!'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copiar'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      final shareBody =
                          '${widget.shareIntro}\n${widget.daoUri}\n${widget.nostrUri}';
                      final openedNative = await widget.ref
                          .read(deviceHardwareServiceProvider)
                          .shareText(
                            text: shareBody,
                            subject: widget.shareSubject,
                          );
                      if (!openedNative && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Link copiado para compartilhar!'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: const Text('Compartilhar'),
                  ),
                ),
              ],
            ),
            if (widget.showOpenLinkAction) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  if (widget.parentContext.mounted) {
                    showOpenDeepLinkSheet(widget.parentContext, widget.ref);
                  }
                },
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text('Abrir link ou código recebido'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

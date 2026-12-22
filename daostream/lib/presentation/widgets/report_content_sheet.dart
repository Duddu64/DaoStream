import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/moderation.dart';
import '../controllers/auth_controller.dart';

/// Resultado devolvido por [showReportContentSheet].
class ReportSubmissionResult {
  final ReportCategory category;
  final String details;
  final bool alsoMuteAuthor;

  const ReportSubmissionResult({
    required this.category,
    required this.details,
    required this.alsoMuteAuthor,
  });
}

/// Exibe bottom sheet categorizado para enviar uma denúncia **NIP-56 (`kind: 1984`)**
/// para posts, vídeos, comentários ou perfis, com opção de silenciar o autor.
Future<ReportSubmissionResult?> showReportContentSheet(
  BuildContext context, {
  required String targetLabel,
  String? targetPubKey,
  String? targetEventId,
  AddressableCoordinate? targetCoordinate,
  bool showMuteOption = true,
}) {
  return showModalBottomSheet<ReportSubmissionResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ReportContentSheet(
      targetLabel: targetLabel,
      targetPubKey: targetPubKey,
      targetEventId: targetEventId,
      targetCoordinate: targetCoordinate,
      showMuteOption: showMuteOption,
    ),
  );
}

class _ReportContentSheet extends ConsumerStatefulWidget {
  final String targetLabel;
  final String? targetPubKey;
  final String? targetEventId;
  final AddressableCoordinate? targetCoordinate;
  final bool showMuteOption;

  const _ReportContentSheet({
    required this.targetLabel,
    this.targetPubKey,
    this.targetEventId,
    this.targetCoordinate,
    this.showMuteOption = true,
  });

  @override
  ConsumerState<_ReportContentSheet> createState() =>
      _ReportContentSheetState();
}

class _ReportContentSheetState extends ConsumerState<_ReportContentSheet> {
  static const List<({ReportCategory category, String title, String subtitle})>
  _options = [
    (
      category: ReportCategory.spam,
      title: 'Spam ou golpe (phishing)',
      subtitle: 'Conteúdo repetitivo, links enganosos ou propaganda abusiva',
    ),
    (
      category: ReportCategory.nudity,
      title: 'NSFW / Conteúdo adulto sem aviso',
      subtitle: 'Conteúdo sensível publicado sem marcação 18+ ou spoiler',
    ),
    (
      category: ReportCategory.illegal,
      title: 'Conteúdo ilegal ou abuso grave',
      subtitle: 'Violação grave de segurança, violência extrema ou ilegalidade',
    ),
    (
      category: ReportCategory.profanity,
      title: 'Assédio, ofensas ou ódio',
      subtitle: 'Ataques pessoais, ameaças ou discurso de ódio',
    ),
    (
      category: ReportCategory.impersonation,
      title: 'Falsidade ideológica',
      subtitle: 'Conta se passando por outro autor, tradutor ou usuário',
    ),
    (
      category: ReportCategory.copyright,
      title: 'Direitos autorais (DMCA)',
      subtitle: 'Uso indevido de obra, arte ou mídia protegida',
    ),
    (
      category: ReportCategory.other,
      title: 'Outro motivo',
      subtitle: 'Descreva abaixo o problema encontrado',
    ),
  ];

  ReportCategory _selected = ReportCategory.spam;
  bool _alsoMuteAuthor = true;
  bool _submitting = false;
  final _detailsController = TextEditingController();

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com sua conta NOSTR na aba Perfil para enviar denúncias NIP-56.',
          ),
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      await ref.read(libraryRepositoryProvider).publishReport(
        signer: session.signer!,
        category: _selected,
        targetPubKey: widget.targetPubKey,
        targetEventId: widget.targetEventId,
        targetCoordinate: widget.targetCoordinate,
        details: _detailsController.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        ReportSubmissionResult(
          category: _selected,
          details: _detailsController.text.trim(),
          alsoMuteAuthor: widget.showMuteOption && _alsoMuteAuthor,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erro ao enviar denúncia: $e')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flag_outlined, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Denunciar ${widget.targetLabel} (NIP-56)',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Sua denúncia é assinada e enviada aos relays NOSTR (`kind: 1984`).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            for (final opt in _options)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _selected = opt.category),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _selected == opt.category
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 20,
                        color: _selected == opt.category
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              opt.title,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              opt.subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _detailsController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Detalhes adicionais (opcional)',
                hintText: 'Explique brevemente o ocorrido...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (widget.showMuteOption && widget.targetPubKey != null) ...[
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _alsoMuteAuthor,
                onChanged: (v) => setState(() => _alsoMuteAuthor = v ?? false),
                title: const Text('Também silenciar este autor no meu Feed'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: cs.error,
                  foregroundColor: cs.onError,
                ),
                icon: _submitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_outlined, size: 18),
                label: Text(_submitting ? 'Enviando...' : 'Enviar denúncia'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Diálogo explícito de verificação de maioridade (**18+**) exigido antes de
/// habilitar conteúdo adulto/NSFW nas Configurações.
Future<bool> showAge18PlusConfirmationDialog(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.shield_outlined, color: Colors.orange),
          SizedBox(width: 8),
          Expanded(child: Text('Verificação de Idade (18+)')),
        ],
      ),
      content: const Text(
        'Ativar o filtro NSFW permite exibir obras e posts marcados como conteúdo adulto ou sensível.\n\n'
        'Você confirma que tem 18 anos ou mais e deseja visualizar esse tipo de conteúdo de acordo com nossos Termos de Uso?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Tenho 18+ e confirmar'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

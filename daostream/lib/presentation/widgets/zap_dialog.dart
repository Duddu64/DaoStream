import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../controllers/auth_controller.dart';

/// Modal para enviar Zap Lightning (NIP-57 `kind: 9734`) gerando invoice BOLT-11.
class ZapDialog extends ConsumerStatefulWidget {
  final String recipientPubKey;
  final String recipientName;
  final String lud16;
  final String? targetEventId;
  final AddressableCoordinate? targetAddress;

  const ZapDialog({
    super.key,
    required this.recipientPubKey,
    required this.recipientName,
    required this.lud16,
    this.targetEventId,
    this.targetAddress,
  });

  @override
  ConsumerState<ZapDialog> createState() => _ZapDialogState();
}

class _ZapDialogState extends ConsumerState<ZapDialog> {
  static const _presetAmounts = [21, 100, 500, 1000];
  int _selectedSats = 21;
  final _commentController = TextEditingController();
  bool _loading = false;
  String? _bolt11;
  String? _error;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _generateInvoice() async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      setState(
        () => _error = 'Entre com uma conta NOSTR na aba Perfil para enviar Zaps.',
      );
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final config = ref.read(appConfigProvider);
      final result = await ref.read(zapServiceProvider).requestZapInvoice(
        recipientPubKey: widget.recipientPubKey,
        lud16: widget.lud16,
        amountSats: _selectedSats,
        signer: session.signer!,
        relays: config.bootstrapRelays,
        targetEventId: widget.targetEventId,
        targetAddress: widget.targetAddress,
        comment: _commentController.text,
      );
      if (!mounted) return;
      setState(() => _bolt11 = result.bolt11);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.bolt, color: Colors.amber),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Enviar Zap para ${widget.recipientName}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'LNURL: ${widget.lud16}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _presetAmounts.map((sats) {
                return ChoiceChip(
                  label: Text('$sats sats'),
                  selected: _selectedSats == sats,
                  onSelected: _bolt11 != null
                      ? null
                      : (_) => setState(() => _selectedSats = sats),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            if (_bolt11 == null)
              TextField(
                controller: _commentController,
                decoration: const InputDecoration(
                  labelText: 'Mensagem opcional',
                  hintText: 'Ótimo capítulo!',
                ),
              )
            else ...[
              Text(
                'Invoice BOLT-11 ($_selectedSats sats):',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  _bolt11!,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fechar'),
        ),
        if (_bolt11 != null)
          FilledButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _bolt11!));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Invoice BOLT-11 copiada! Cole na sua carteira Lightning.'),
                ),
              );
            },
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copiar invoice'),
          )
        else
          FilledButton.icon(
            onPressed: _loading ? null : _generateInvoice,
            icon: _loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bolt, size: 16),
            label: Text(_loading ? 'Gerando...' : 'Gerar invoice'),
          ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/relay_status.dart';
import '../controllers/auth_controller.dart';

/// Modal para configurar e publicar a lista pessoal de relays **NIP-65 (`kind: 10002`)**.
class RelayManagerSheet extends ConsumerStatefulWidget {
  const RelayManagerSheet({super.key});

  @override
  ConsumerState<RelayManagerSheet> createState() => _RelayManagerSheetState();
}

class _RelayManagerSheetState extends ConsumerState<RelayManagerSheet> {
  final _urlController = TextEditingController();
  late List<RelayEntity> _relays;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(authControllerProvider).value;
    final cached = session?.pubKeyHex != null
        ? ref.read(localEventStoreProvider).getRelayList(session!.pubKeyHex!)
        : null;
    if (cached != null && cached.relays.isNotEmpty) {
      _relays = List<RelayEntity>.of(cached.relays);
    } else {
      _relays = ref
          .read(appConfigProvider)
          .bootstrapRelays
          .map((u) => RelayEntity(url: u, isReadEnabled: true, isWriteEnabled: true))
          .toList();
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _addRelay() {
    final raw = _urlController.text.trim();
    if (!raw.startsWith('wss://')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Use uma URL de relay começando com wss://')),
      );
      return;
    }
    final normalized = raw.replaceFirst(RegExp(r'/$'), '');
    if (_relays.any((r) => r.url == normalized)) return;

    setState(() {
      _relays.add(
        RelayEntity(url: normalized, isReadEnabled: true, isWriteEnabled: true),
      );
      _urlController.clear();
    });
  }

  Future<void> _publishNip65() async {
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Conecte sua conta NOSTR para publicar sua lista NIP-65.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await ref.read(libraryRepositoryProvider).saveRelayList(
        relays: _relays,
        signer: session.signer!,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lista de relays NIP-65 publicada!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar NIP-65: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Meus Relays (NIP-65 / Outbox)',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _urlController,
                    decoration: const InputDecoration(
                      hintText: 'wss://relay.exemplo.com',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Adicionar relay',
                  onPressed: _addRelay,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < _relays.length; i++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _relays[i].url,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Wrap(
                  spacing: 6,
                  children: [
                    FilterChip(
                      label: const Text('Read'),
                      selected: _relays[i].isReadEnabled,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) {
                        setState(() {
                          _relays[i] = RelayEntity(
                            url: _relays[i].url,
                            isReadEnabled: v,
                            isWriteEnabled: _relays[i].isWriteEnabled,
                          );
                        });
                      },
                    ),
                    FilterChip(
                      label: const Text('Write'),
                      selected: _relays[i].isWriteEnabled,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) {
                        setState(() {
                          _relays[i] = RelayEntity(
                            url: _relays[i].url,
                            isReadEnabled: _relays[i].isReadEnabled,
                            isWriteEnabled: v,
                          );
                        });
                      },
                    ),
                  ],
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => setState(() => _relays.removeAt(i)),
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saving || _relays.isEmpty ? null : _publishNip65,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text(_saving ? 'Publicando...' : 'Publicar NIP-65 (kind 10002)'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

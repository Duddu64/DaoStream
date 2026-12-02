import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/direct_message.dart';
import '../controllers/auth_controller.dart';

final incomingDirectMessagesProvider =
    StreamProvider.autoDispose<List<DirectMessageEntity>>((ref) async* {
      final session = await ref.watch(authControllerProvider.future);
      if (!session.isAuthenticated) {
        yield const <DirectMessageEntity>[];
        return;
      }

      final service = ref.watch(nip17DmServiceProvider);
      final byId = <String, DirectMessageEntity>{};
      yield const <DirectMessageEntity>[];

      await for (final dm in service.listenIncomingMessages(session.signer!)) {
        byId[dm.id] = dm;
        final sorted = byId.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        yield List.unmodifiable(sorted);
      }
    });

/// Caixa de Mensagens Privadas Gift-Wrapped (NIP-17 + NIP-59 + NIP-44 v2).
class MessagesScreen extends ConsumerStatefulWidget {
  const MessagesScreen({super.key});

  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
  final _recipientController = TextEditingController();
  final _messageController = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _recipientController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  String? _resolvePubKey(String raw) {
    final trimmed = raw.trim();
    if (isValidHex64(trimmed)) return trimmed.toLowerCase();
    if (trimmed.startsWith('npub1')) {
      try {
        final decoded = ref
            .read(nostrInstanceProvider)
            .services
            .bech32
            .decodeNpubKeyToPublicKey(trimmed);
        return isValidHex64(decoded) ? decoded.toLowerCase() : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<void> _send() async {
    final recipientHex = _resolvePubKey(_recipientController.text);
    final body = _messageController.text.trim();
    if (recipientHex == null || body.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Informe um npub1.../hex válido e uma mensagem.'),
        ),
      );
      return;
    }

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Conecte sua identidade NOSTR na aba Perfil primeiro.'),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await ref.read(nip17DmServiceProvider).sendDirectMessage(
        recipientPubKey: recipientHex,
        content: body,
        senderSigner: session.signer!,
      );
      _messageController.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('DM NIP-17 enviada com criptografia Gift-Wrap!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao enviar DM: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authAsync = ref.watch(authControllerProvider);
    final messagesAsync = ref.watch(incomingDirectMessagesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mensagens Privadas (NIP-17)'),
      ),
      body: authAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Erro: $err')),
        data: (session) {
          if (!session.isAuthenticated) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Crie ou importe uma identidade NOSTR na aba Perfil para trocar mensagens privadas NIP-17.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _recipientController,
                          decoration: const InputDecoration(
                            labelText: 'Destinatário (npub1... ou hex)',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _messageController,
                                decoration: const InputDecoration(
                                  hintText: 'Mensagem privada cifrada (NIP-44)...',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filled(
                              onPressed: _sending ? null : _send,
                              icon: _sending
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.lock_outline),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: messagesAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (err, _) => Center(child: Text('Erro: $err')),
                  data: (messages) {
                    if (messages.isEmpty) {
                      return const Center(
                        child: Text('Nenhuma mensagem privada recebida ainda.'),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: messages.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final dm = messages[index];
                        final isMine = dm.senderPubKey == session.pubKeyHex;
                        final peer = isMine
                            ? dm.recipientPubKey
                            : dm.senderPubKey;
                        return Card(
                          child: ListTile(
                            leading: Icon(
                              isMine ? Icons.call_made : Icons.call_received,
                            ),
                            title: Text(dm.content),
                            subtitle: Text(
                              '${isMine ? 'Para' : 'De'}: ${Nip19Helper.formatShortPubKey(peer)}',
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

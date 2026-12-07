import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/direct_message.dart';
import '../controllers/auth_controller.dart';
import '../controllers/profile_controller.dart';
import 'user_profile_screen.dart';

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
        yield List<DirectMessageEntity>.unmodifiable(sorted);
      }
    });

/// Mensagens enviadas otimisticamente nesta sessão (exibidas imediatamente
/// no chat mesmo antes do eco NIP-17 pelos relays).
class SentDirectMessagesNotifier extends Notifier<List<DirectMessageEntity>> {
  @override
  List<DirectMessageEntity> build() => const <DirectMessageEntity>[];

  void addSent(DirectMessageEntity dm) {
    if (state.any((existing) => existing.id == dm.id)) return;
    state = List<DirectMessageEntity>.unmodifiable([...state, dm]);
  }
}

final sentDirectMessagesProvider =
    NotifierProvider<SentDirectMessagesNotifier, List<DirectMessageEntity>>(
      SentDirectMessagesNotifier.new,
    );

class ConversationThread {
  final String peerPubKey;
  final List<DirectMessageEntity> messages; // ordem cronológica crescente

  const ConversationThread({
    required this.peerPubKey,
    required this.messages,
  });

  DirectMessageEntity get lastMessage => messages.last;
}

/// Agrupa mensagens recebidas + enviadas em conversas por contato (`peerPubKey`),
/// ordenadas pela atividade mais recente.
final groupedConversationsProvider =
    Provider.autoDispose<AsyncValue<List<ConversationThread>>>((ref) {
      final authSession = ref.watch(authControllerProvider).value;
      final myPk = authSession?.pubKeyHex?.toLowerCase();
      final incomingAsync = ref.watch(incomingDirectMessagesProvider);
      final sent = ref.watch(sentDirectMessagesProvider);

      return incomingAsync.whenData((incoming) {
        if (myPk == null) return const <ConversationThread>[];

        final dedupById = <String, DirectMessageEntity>{
          for (final dm in incoming) dm.id: dm,
          for (final dm in sent) dm.id: dm,
        };

        final grouped = <String, List<DirectMessageEntity>>{};
        for (final dm in dedupById.values) {
          final isMine = dm.senderPubKey.toLowerCase() == myPk;
          final peer = (isMine ? dm.recipientPubKey : dm.senderPubKey)
              .toLowerCase();
          if (!isValidHex64(peer)) continue;
          grouped.putIfAbsent(peer, () => <DirectMessageEntity>[]).add(dm);
        }

        final threads = grouped.entries.map((entry) {
          final sortedAsc = List<DirectMessageEntity>.of(entry.value)
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
          return ConversationThread(
            peerPubKey: entry.key,
            messages: List<DirectMessageEntity>.unmodifiable(sortedAsc),
          );
        }).toList()
          ..sort(
            (a, b) => b.lastMessage.createdAt.compareTo(a.lastMessage.createdAt),
          );

        return List<ConversationThread>.unmodifiable(threads);
      });
    });

/// Caixa de Mensagens Privadas Gift-Wrapped (NIP-17 + NIP-59 + NIP-44 v2),
/// organizada em **Lista de Conversas → Tela de Chat por Contato**.
class MessagesScreen extends ConsumerStatefulWidget {
  final String? initialRecipientPubKey;

  const MessagesScreen({super.key, this.initialRecipientPubKey});

  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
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

  Future<void> _openNewConversationDialog() async {
    final controller = TextEditingController();
    final peerHex = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nova conversa privada (NIP-17)'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Destinatário (npub1... ou hex)',
            hintText: 'npub1...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final resolved = _resolvePubKey(controller.text);
              if (resolved == null) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(
                    content: Text('Informe um npub1... ou hex de 64 caracteres válido.'),
                  ),
                );
                return;
              }
              Navigator.of(ctx).pop(resolved);
            },
            child: const Text('Abrir chat'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (peerHex != null && mounted) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ConversationChatScreen(peerPubKey: peerHex),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Se aberta a partir de um perfil específico, vai direto ao chat com o contato.
    final initialPeer = widget.initialRecipientPubKey != null
        ? _resolvePubKey(widget.initialRecipientPubKey!)
        : null;
    if (initialPeer != null) {
      return ConversationChatScreen(peerPubKey: initialPeer);
    }

    final authAsync = ref.watch(authControllerProvider);
    final conversationsAsync = ref.watch(groupedConversationsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mensagens (NIP-17)'),
        actions: [
          IconButton(
            tooltip: 'Atualizar mensagens',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(incomingDirectMessagesProvider),
          ),
        ],
      ),
      floatingActionButton: authAsync.value?.isAuthenticated == true
          ? FloatingActionButton.extended(
              onPressed: _openNewConversationDialog,
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Nova conversa'),
            )
          : null,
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

          return conversationsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('Erro: $err')),
            data: (threads) {
              if (threads.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.lock_outline, size: 48),
                        const SizedBox(height: 12),
                        Text(
                          'Nenhuma conversa privada ainda.',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Suas DMs usam Gift-Wrap NIP-17 + criptografia NIP-44 v2 de ponta a ponta.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _openNewConversationDialog,
                          icon: const Icon(Icons.add_comment_outlined),
                          label: const Text('Iniciar conversa'),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 88),
                itemCount: threads.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) => _ConversationListTile(
                  thread: threads[index],
                  myPubKeyHex: session.pubKeyHex!.toLowerCase(),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _ConversationListTile extends ConsumerWidget {
  final ConversationThread thread;
  final String myPubKeyHex;

  const _ConversationListTile({
    required this.thread,
    required this.myPubKeyHex,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final profile = ref.watch(profileByPubKeyProvider(thread.peerPubKey)).value;
    final shortNpub = Nip19Helper.formatShortPubKey(thread.peerPubKey);
    final displayName =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName.toLowerCase() != thread.peerPubKey
        ? profile.preferredName
        : shortNpub;

    final last = thread.lastMessage;
    final isMine = last.senderPubKey.toLowerCase() == myPubKeyHex;
    final preview = '${isMine ? 'Você: ' : ''}${last.content}';

    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundImage: profile?.pictureUrl != null
              ? NetworkImage(profile!.pictureUrl!)
              : null,
          child: Text(
            displayName.isNotEmpty
                ? displayName.characters.first.toUpperCase()
                : '?',
          ),
        ),
        title: Text(
          displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          preview,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              _formatShortTime(last.createdAt),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${thread.messages.length}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
        ),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  ConversationChatScreen(peerPubKey: thread.peerPubKey),
            ),
          );
        },
      ),
    );
  }
}

/// Tela de Chat 1:1 criptografado ponta a ponta (NIP-17 + NIP-59 + NIP-44 v2).
class ConversationChatScreen extends ConsumerStatefulWidget {
  final String peerPubKey;

  const ConversationChatScreen({super.key, required this.peerPubKey});

  @override
  ConsumerState<ConversationChatScreen> createState() =>
      _ConversationChatScreenState();
}

class _ConversationChatScreenState
    extends ConsumerState<ConversationChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final body = _messageController.text.trim();
    if (body.isEmpty || _sending) return;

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
      final sentDm = await ref.read(nip17DmServiceProvider).sendDirectMessage(
        recipientPubKey: widget.peerPubKey,
        content: body,
        senderSigner: session.signer!,
      );
      ref.read(sentDirectMessagesProvider.notifier).addSent(sentDm);
      _messageController.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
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
    final theme = Theme.of(context);
    final peerPk = widget.peerPubKey.toLowerCase();
    final profile = ref.watch(profileByPubKeyProvider(peerPk)).value;
    final authSession = ref.watch(authControllerProvider).value;
    final myPk = authSession?.pubKeyHex?.toLowerCase();
    final conversations = ref.watch(groupedConversationsProvider).value ?? [];
    final thread = conversations
        .where((c) => c.peerPubKey == peerPk)
        .firstOrNull;
    final messages = thread?.messages ?? const <DirectMessageEntity>[];

    final shortNpub = Nip19Helper.formatShortPubKey(peerPk);
    final displayName =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName.toLowerCase() != peerPk
        ? profile.preferredName
        : shortNpub;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => UserProfileScreen(pubKeyHex: peerPk),
              ),
            );
          },
          child: Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: theme.colorScheme.primaryContainer,
                foregroundImage: profile?.pictureUrl != null
                    ? NetworkImage(profile!.pictureUrl!)
                    : null,
                child: Text(
                  displayName.isNotEmpty
                      ? displayName.characters.first.toUpperCase()
                      : '?',
                  style: theme.textTheme.labelMedium,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      'Criptografado ponta a ponta (NIP-17)',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Envie a primeira mensagem cifrada para $displayName.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final dm = messages[index];
                      final isMine =
                          myPk != null && dm.senderPubKey.toLowerCase() == myPk;
                      return Align(
                        alignment: isMine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * 0.76,
                          ),
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: isMine
                                ? theme.colorScheme.primaryContainer
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(16),
                              topRight: const Radius.circular(16),
                              bottomLeft: Radius.circular(isMine ? 16 : 4),
                              bottomRight: Radius.circular(isMine ? 4 : 16),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                dm.content,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: isMine
                                      ? theme.colorScheme.onPrimaryContainer
                                      : theme.colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _formatShortTime(dm.createdAt),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Material(
              elevation: 4,
              color: theme.colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _messageController,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Mensagem privada cifrada (NIP-44)...',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Enviar DM cifrada (NIP-17)',
                      onPressed: _sending ? null : _send,
                      icon: _sending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.lock_outline, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatShortTime(DateTime timestamp) {
  final local = timestamp.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

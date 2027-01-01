import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/services/local_file_reader.dart';
import '../../domain/entities/direct_message.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/profile_controller.dart';
import '../routing/deep_link_navigator.dart';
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

/// Rastreia a última leitura de cada conversa DM (`peerPubKey -> timestamp`)
/// para calcular o badge de mensagens não lidas.
class DmReadTimestampsNotifier extends Notifier<Map<String, DateTime>> {
  @override
  Map<String, DateTime> build() => const <String, DateTime>{};

  void markConversationRead(String peerPubKey, {DateTime? at}) {
    final norm = peerPubKey.trim().toLowerCase();
    if (norm.isEmpty) return;
    final ts = (at ?? DateTime.now()).toUtc();
    final prev = state[norm];
    if (prev != null && !ts.isAfter(prev)) return;
    state = Map<String, DateTime>.unmodifiable(<String, DateTime>{
      ...state,
      norm: ts,
    });
  }
}

final dmReadTimestampsProvider =
    NotifierProvider<DmReadTimestampsNotifier, Map<String, DateTime>>(
      DmReadTimestampsNotifier.new,
    );

/// Total de mensagens privadas NIP-17 recebidas ainda não lidas na sessão.
final unreadDirectMessagesCountProvider = Provider<int>((ref) {
  final authSession = ref.watch(authControllerProvider).value;
  final myPk = authSession?.pubKeyHex?.toLowerCase();
  if (myPk == null) return 0;

  final incoming = ref.watch(incomingDirectMessagesProvider).value;
  if (incoming == null || incoming.isEmpty) return 0;

  final readAtByPeer = ref.watch(dmReadTimestampsProvider);
  var unread = 0;
  for (final dm in incoming) {
    final sender = dm.senderPubKey.toLowerCase();
    if (sender == myPk) continue;
    final lastRead = readAtByPeer[sender];
    if (lastRead == null || dm.createdAt.toUtc().isAfter(lastRead)) {
      unread++;
    }
  }
  return unread;
});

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
    final peerHex = await showDialog<String>(
      context: context,
      builder: (_) => _NewConversationDialog(resolvePubKey: _resolvePubKey),
    );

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
    final lastRead = ref.watch(
      dmReadTimestampsProvider.select((m) => m[thread.peerPubKey]),
    );
    final unreadCount = thread.messages.where((m) {
      if (m.senderPubKey.toLowerCase() == myPubKeyHex) return false;
      return lastRead == null || m.createdAt.toUtc().isAfter(lastRead);
    }).length;

    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primaryContainer,
          foregroundImage: profile?.pictureUrl != null
              ? ResizeImage.resizeIfNeeded(
                  160,
                  null,
                  NetworkImage(profile!.pictureUrl!),
                )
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
            if (unreadCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  unreadCount > 99 ? '99+' : '$unreadCount',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 10,
                  ),
                ),
              )
            else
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
  bool _uploadingImage = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(dmReadTimestampsProvider.notifier)
          .markConversationRead(widget.peerPubKey);
    });
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send([String? overrideBody]) async {
    final body = (overrideBody ?? _messageController.text).trim();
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
      ref
          .read(dmReadTimestampsProvider.notifier)
          .markConversationRead(widget.peerPubKey);
      if (overrideBody == null) {
        _messageController.clear();
      }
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

  Future<void> _pickAndSendImage() async {
    if (_sending || _uploadingImage) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Conecte sua identidade NOSTR na aba Perfil primeiro.'),
        ),
      );
      return;
    }

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result == null || result.files.isEmpty || !mounted) return;
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) return;

      final payload = validateImageBytes(bytes, fileName: file.name);
      setState(() => _uploadingImage = true);
      final asset = await ref
          .read(blossomClientProvider)
          .uploadMedia(
            bytes: payload.bytes,
            mimeType: payload.mimeType,
            serverUrls: ref.read(appConfigProvider).blossomServers,
            signer: session.signer!,
          );
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      await _send(asset.url);
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao enviar imagem: $e')),
      );
    }
  }

  Future<void> _pickAndRecommendWork() async {
    if (_sending) return;
    final byKey = <String, WorkEntity>{};
    for (final w in ref
        .read(localEventStoreProvider)
        .searchWorks(includeNsfw: true)) {
      byKey[w.canonicalKey] = w;
    }
    final lib = ref.read(libraryControllerProvider);
    for (final list in lib.worksByCategory.values) {
      for (final w in list) {
        byKey.putIfAbsent(w.canonicalKey, () => w);
      }
    }
    final works = byKey.values.toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    if (works.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Nenhuma obra em cache ainda. Abra o Explorar para carregar o catálogo.',
          ),
        ),
      );
      return;
    }

    final picked = await showModalBottomSheet<WorkEntity>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'Recomendar obra no chat',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: works.length,
                  itemBuilder: (_, idx) {
                    final w = works[idx];
                    return ListTile(
                      leading: const Icon(Icons.auto_stories_outlined),
                      title: Text(w.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(w.workType.name.toUpperCase()),
                      onTap: () => Navigator.of(ctx).pop(w),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final link = DaoStreamDeepLink.buildWorkUri(picked.coordinate);
    await _send('📚 Recomendo: ${picked.title}\n$link');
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
                    ? ResizeImage.resizeIfNeeded(
                        128,
                        null,
                        NetworkImage(profile!.pictureUrl!),
                      )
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
                              _RichDmBubbleContent(
                                content: dm.content,
                                textColor: isMine
                                    ? theme.colorScheme.onPrimaryContainer
                                    : theme.colorScheme.onSurface,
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
                padding: const EdgeInsets.fromLTRB(6, 8, 12, 10),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Enviar foto (Blossom)',
                      onPressed: (_sending || _uploadingImage)
                          ? null
                          : _pickAndSendImage,
                      icon: _uploadingImage
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.photo_outlined, size: 20),
                    ),
                    IconButton(
                      tooltip: 'Recomendar obra',
                      onPressed: _sending ? null : _pickAndRecommendWork,
                      icon: const Icon(Icons.auto_stories_outlined, size: 20),
                    ),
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

/// Renderiza o conteúdo de uma bolha DM NIP-17 detectando automaticamente
/// imagens HTTPS (com preview clicável) e links de obras (`daostream://work/...` / `nostr:naddr1...`).
class _RichDmBubbleContent extends ConsumerWidget {
  static final RegExp _imageUrlRe = RegExp(
    r'https://[^\s<>"\)\]]+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^\s<>"\)\]]*)?',
    caseSensitive: false,
  );
  static final RegExp _workLinkRe = RegExp(
    r'(?:daostream://work/[^\s]+|nostr:(?:naddr1[0-9a-z]+|35001:[0-9a-f]{64}:[^\s]+))',
    caseSensitive: false,
  );

  final String content;
  final Color textColor;

  const _RichDmBubbleContent({
    required this.content,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final imageMatch = _imageUrlRe.firstMatch(content);
    final imageUrl = imageMatch != null
        ? NostrUrlValidator.sanitizeHttpsUrl(imageMatch.group(0))
        : null;
    final workMatch = _workLinkRe.firstMatch(content);
    final workLinkRaw = workMatch?.group(0);
    final parsedWorkLink = workLinkRaw != null
        ? DaoStreamDeepLink.tryParse(workLinkRaw)
        : null;
    final workCoord = parsedWorkLink?.type == DaoStreamDeepLinkType.work
        ? parsedWorkLink!.workCoordinate
        : null;

    var cleanedText = content;
    if (imageUrl != null) {
      cleanedText = cleanedText.replaceAll(imageMatch!.group(0)!, '');
    }
    if (workCoord != null && workLinkRaw != null) {
      cleanedText = cleanedText.replaceAll(workLinkRaw, '');
    }
    cleanedText = cleanedText.trim();

    final cachedWork = workCoord != null
        ? (ref.read(localEventStoreProvider).getWork(workCoord) ??
              ref.read(libraryControllerProvider).findWorkByCoordinate(workCoord))
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (cleanedText.isNotEmpty)
          Text(
            cleanedText,
            style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
          ),
        if (imageUrl != null) ...[
          if (cleanedText.isNotEmpty) const SizedBox(height: 6),
          GestureDetector(
            onTap: () {
              showDialog<void>(
                context: context,
                builder: (ctx) => Dialog.fullscreen(
                  backgroundColor: Colors.black,
                  child: Stack(
                    children: [
                      Center(
                        child: InteractiveViewer(
                          child: Image.network(imageUrl, cacheWidth: 1440),
                        ),
                      ),
                      Positioned(
                        top: 12,
                        right: 12,
                        child: SafeArea(
                          child: IconButton.filledTonal(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 220,
                  maxHeight: 220,
                ),
                child: Image.network(
                  imageUrl,
                  fit: BoxFit.cover,
                  cacheWidth: 440,
                  errorBuilder: (_, _, _) => const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (workCoord != null && workLinkRaw != null) ...[
          if (cleanedText.isNotEmpty || imageUrl != null)
            const SizedBox(height: 6),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => handleDaoStreamDeepLink(context, ref, workLinkRaw),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_stories_rounded,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          cachedWork?.title ?? workCoord.identifier,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Toque para abrir obra no DaoStream',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _NewConversationDialog extends StatefulWidget {
  final String? Function(String raw) resolvePubKey;

  const _NewConversationDialog({required this.resolvePubKey});

  @override
  State<_NewConversationDialog> createState() => _NewConversationDialogState();
}

class _NewConversationDialogState extends State<_NewConversationDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final resolved = widget.resolvePubKey(_controller.text);
    if (resolved == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Informe um npub1... ou hex de 64 caracteres válido.'),
        ),
      );
      return;
    }
    Navigator.of(context).pop(resolved);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nova conversa privada (NIP-17)'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: const InputDecoration(
          labelText: 'Destinatário (npub1... ou hex)',
          hintText: 'npub1...',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Abrir chat'),
        ),
      ],
    );
  }
}

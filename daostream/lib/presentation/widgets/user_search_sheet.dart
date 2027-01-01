import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/user_profile.dart';
import '../controllers/follow_controller.dart';
import '../screens/user_profile_screen.dart';

Future<void> showUserSearchSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const UserSearchSheet(),
  );
}

/// Busca de usuários NOSTR por nome, NIP-05, `npub1...` ou pubkey hex.
///
/// Combina resultados instantâneos do cache local (`SQLite` / memória) com
/// consulta remota aos relays (`kind: 0` / NIP-50 `search`).
class UserSearchSheet extends ConsumerStatefulWidget {
  const UserSearchSheet({super.key});

  @override
  ConsumerState<UserSearchSheet> createState() => _UserSearchSheetState();
}

class _UserSearchSheetState extends ConsumerState<UserSearchSheet> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<UserProfileEntity> _results = const <UserProfileEntity>[];
  String? _directPubKeyHex;
  bool _searchingRemote = false;

  @override
  void initState() {
    super.initState();
    _results = ref.read(localEventStoreProvider).searchProfiles('', limit: 25);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String? _resolveDirectPubKey(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (isValidHex64(trimmed)) return trimmed.toLowerCase();
    final cleaned = trimmed.startsWith('nostr:')
        ? trimmed.substring('nostr:'.length)
        : trimmed;
    if (cleaned.startsWith('npub1')) {
      return Nip19Helper.tryDecodeNpub(cleaned);
    }
    return null;
  }

  void _onQueryChanged(String value) {
    final trimmed = value.trim();
    final directHex = _resolveDirectPubKey(trimmed);
    final localQuery = directHex ?? trimmed;
    final localMatches = ref
        .read(localEventStoreProvider)
        .searchProfiles(localQuery, limit: 25);

    setState(() {
      _directPubKeyHex = directHex;
      _results = localMatches;
    });

    _debounce?.cancel();
    if (trimmed.length >= 2 || directHex != null) {
      _debounce = Timer(const Duration(milliseconds: 350), () {
        unawaited(_searchRemote(trimmed, directHex: directHex));
      });
    }
  }

  Future<void> _searchRemote(String query, {String? directHex}) async {
    if (!mounted) return;
    setState(() => _searchingRemote = true);
    try {
      final dataSource = ref.read(nostrDataSourceProvider);
      final store = ref.read(localEventStoreProvider);
      await dataSource.initRelays();

      final filter = directHex != null
          ? NostrFilter(
              kinds: const [NostrKinds.metadata],
              authors: [directHex],
              limit: 2,
            )
          : NostrFilter(
              kinds: const [NostrKinds.metadata],
              search: query,
              limit: 20,
            );

      await dataSource
          .subscribeFilters([filter])
          .take(20)
          .timeout(
            const Duration(seconds: 3),
            onTimeout: (sink) => sink.close(),
          )
          .forEach(store.upsertEvent);

      if (!mounted) return;
      final refreshed = store.searchProfiles(directHex ?? query, limit: 25);
      setState(() => _results = refreshed);
    } catch (e) {
      ref.read(appLoggerProvider).warning(
        'UserSearch',
        'Busca remota de perfis falhou (mantendo resultados locais)',
        error: e,
      );
    } finally {
      if (mounted) setState(() => _searchingRemote = false);
    }
  }

  void _openUserProfile(String pubKeyHex) {
    Navigator.of(context).pop();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(pubKeyHex: pubKeyHex),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final followState = ref.watch(followControllerProvider);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Buscar usuários NOSTR',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _onQueryChanged,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.person_search_outlined),
                hintText: 'Nome, NIP-05 (user@dominio) ou npub1...',
                suffixIcon: _searchingRemote
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : (_controller.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                _controller.clear();
                                _onQueryChanged('');
                              },
                            )
                          : null),
              ),
            ),
            if (_directPubKeyHex != null) ...[
              const SizedBox(height: 8),
              Card(
                color: cs.primaryContainer.withValues(alpha: 0.45),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: cs.primary,
                    child: Icon(Icons.key, color: cs.onPrimary, size: 18),
                  ),
                  title: const Text('Abrir perfil diretamente'),
                  subtitle: Text(
                    Nip19Helper.formatShortPubKey(_directPubKeyHex!),
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  trailing: const Icon(Icons.arrow_forward),
                  onTap: () => _openUserProfile(_directPubKeyHex!),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Nenhum usuário encontrado ainda. Digite um nome, NIP-05 ou cole um npub1...',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _results.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (_, idx) {
                        final user = _results[idx];
                        final isFollowing = followState.isFollowing(user.pubKey);
                        final shortNpub = Nip19Helper.formatShortPubKey(
                          user.pubKey,
                        );
                        final title = user.preferredName.isNotEmpty
                            ? user.preferredName
                            : shortNpub;

                        return Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: cs.surfaceContainerHighest,
                              foregroundImage:
                                  user.pictureUrl != null &&
                                      user.pictureUrl!.isNotEmpty
                                  ? ResizeImage.resizeIfNeeded(
                                      160,
                                      null,
                                      NetworkImage(user.pictureUrl!),
                                    )
                                  : null,
                              child: Text(
                                title.characters.first.toUpperCase(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (user.nip05Verified) ...[
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.verified,
                                    size: 15,
                                    color: cs.primary,
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Text(
                              user.nip05?.isNotEmpty == true
                                  ? user.nip05!
                                  : shortNpub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                            trailing: isFollowing
                                ? OutlinedButton(
                                    onPressed: () => ref
                                        .read(followControllerProvider.notifier)
                                        .toggleFollow(user.pubKey),
                                    child: const Text('Seguindo'),
                                  )
                                : FilledButton.tonal(
                                    onPressed: () => ref
                                        .read(followControllerProvider.notifier)
                                        .toggleFollow(user.pubKey),
                                    child: const Text('Seguir'),
                                  ),
                            onTap: () => _openUserProfile(user.pubKey),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

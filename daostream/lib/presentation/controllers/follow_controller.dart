import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/follow_list.dart';
import 'auth_controller.dart';

class FollowState {
  final List<FollowContact> contacts;
  final Set<String> followedPubKeys;
  final bool isHydrated;
  final bool isUpdating;

  const FollowState({
    this.contacts = const <FollowContact>[],
    this.followedPubKeys = const <String>{},
    this.isHydrated = false,
    this.isUpdating = false,
  });

  bool isFollowing(String pubKeyHex) =>
      followedPubKeys.contains(pubKeyHex.trim().toLowerCase());

  FollowState copyWith({
    List<FollowContact>? contacts,
    Set<String>? followedPubKeys,
    bool? isHydrated,
    bool? isUpdating,
  }) {
    return FollowState(
      contacts: contacts ?? this.contacts,
      followedPubKeys: followedPubKeys ?? this.followedPubKeys,
      isHydrated: isHydrated ?? this.isHydrated,
      isUpdating: isUpdating ?? this.isUpdating,
    );
  }
}

/// Controlador do Grafo Social NIP-02 (`kind: 3` Follow List).
///
/// Hidrata automaticamente a lista de contas seguidas ao autenticar e permite
/// seguir/deixar de seguir com atualização otimista e sincronização nos relays.
class FollowController extends Notifier<FollowState> {
  StreamSubscription<FollowListEntity>? _sub;
  String? _syncedPubKey;
  bool _disposed = false;

  @override
  FollowState build() {
    _disposed = false;
    ref.onDispose(_cleanup);

    ref.listen<AsyncValue<AuthSessionState>>(
      authControllerProvider,
      (_, next) {
        if (_disposed) return;
        _handleSession(next.value);
      },
    );

    Future<void>.microtask(() {
      if (_disposed) return;
      _handleSession(ref.read(authControllerProvider).value);
    });

    return const FollowState();
  }

  void _handleSession(AuthSessionState? session) {
    if (session != null && session.isAuthenticated) {
      if (_syncedPubKey != session.pubKeyHex) {
        _startListening(session.pubKeyHex!);
      }
    } else {
      _sub?.cancel();
      _sub = null;
      _syncedPubKey = null;
      if (state.followedPubKeys.isNotEmpty || state.isHydrated) {
        state = const FollowState();
      }
    }
  }

  void _startListening(String ownerPubKey) {
    _sub?.cancel();
    _syncedPubKey = ownerPubKey;

    _sub = ref
        .read(libraryRepositoryProvider)
        .listenToFollowList(ownerPubKey)
        .listen(
          (followList) {
            if (_disposed) return;
            state = state.copyWith(
              contacts: List<FollowContact>.unmodifiable(followList.contacts),
              followedPubKeys: Set<String>.unmodifiable(
                followList.followedPubKeys.map((p) => p.toLowerCase()),
              ),
              isHydrated: true,
            );
          },
          onError: (_) {
            if (_disposed) return;
            state = state.copyWith(isHydrated: true);
          },
          onDone: () {
            if (_disposed) return;
            state = state.copyWith(isHydrated: true);
          },
        );
  }

  /// Alterna seguir/deixar de seguir [targetPubKey] publicando NIP-02 (`kind: 3`).
  /// Retorna `true` se o usuário agora segue [targetPubKey], ou `false` caso contrário.
  Future<bool> toggleFollow(String targetPubKey) async {
    final normalized = targetPubKey.trim().toLowerCase();
    if (!isValidHex64(normalized)) {
      throw const FormatException('Chave pública inválida.');
    }

    final session = await ref.read(authControllerProvider.future);
    if (!session.isAuthenticated) {
      throw StateError(
        'Entre com uma conta NOSTR na aba Perfil para seguir outros usuários.',
      );
    }

    final previousContacts = state.contacts;
    final previous = state.followedPubKeys;
    final willFollow = !previous.contains(normalized);
    final nextContacts = List<FollowContact>.of(previousContacts);
    if (willFollow) {
      if (!nextContacts.any((c) => c.pubKey.toLowerCase() == normalized)) {
        nextContacts.add(FollowContact(pubKey: normalized));
      }
    } else {
      nextContacts.removeWhere((c) => c.pubKey.toLowerCase() == normalized);
    }
    final nextSet = nextContacts.map((c) => c.pubKey.toLowerCase()).toSet();

    state = state.copyWith(
      contacts: List<FollowContact>.unmodifiable(nextContacts),
      followedPubKeys: Set<String>.unmodifiable(nextSet),
      isHydrated: true,
      isUpdating: true,
    );

    try {
      await ref.read(libraryRepositoryProvider).saveFollowList(
        followList: FollowListEntity(
          ownerPubKey: session.pubKeyHex!,
          contacts: nextContacts,
          updatedAt: DateTime.now().toUtc(),
        ),
        signer: session.signer!,
      );
      if (!_disposed) {
        state = state.copyWith(isUpdating: false);
      }
      return willFollow;
    } catch (_) {
      if (!_disposed) {
        state = state.copyWith(
          contacts: previousContacts,
          followedPubKeys: previous,
          isUpdating: false,
        );
      }
      rethrow;
    }
  }

  void _cleanup() {
    _disposed = true;
    _sub?.cancel();
    _sub = null;
  }
}

final followControllerProvider =
    NotifierProvider<FollowController, FollowState>(FollowController.new);

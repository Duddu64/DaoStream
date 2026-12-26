import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/repositories/profile_repository.dart';

/// Coordenador de *batching* para metadados `kind: 0`:
/// acumula múltiplos `pubkeys` pedidos por `PostCard`s em uma janela de 80 ms
/// e dispara **1 única subscription `REQ`** fechada após 3s, com TTL de 10 min.
class ProfileBatchCoordinator {
  final IProfileRepository _repo;
  final Duration batchWindow;
  final Duration fetchTimeout;
  final Duration cacheTtl;

  final Map<String, UserProfileEntity> _memoryCache =
      <String, UserProfileEntity>{};
  final Map<String, DateTime> _lastFetchedAt = <String, DateTime>{};
  final Set<String> _pendingPubKeys = <String>{};
  final Set<String> _inFlightPubKeys = <String>{};
  final StreamController<UserProfileEntity> _updates =
      StreamController<UserProfileEntity>.broadcast();
  final List<StreamSubscription<UserProfileEntity>> _activeSubs = [];
  final Set<Timer> _activeTimers = <Timer>{};

  Timer? _flushTimer;
  bool _disposed = false;

  ProfileBatchCoordinator(
    this._repo, {
    this.batchWindow = const Duration(milliseconds: 80),
    this.fetchTimeout = const Duration(seconds: 3),
    this.cacheTtl = const Duration(minutes: 10),
  });

  Stream<UserProfileEntity> get updates => _updates.stream;

  UserProfileEntity? getImmediate(String pubkey) {
    final norm = pubkey.trim().toLowerCase();
    return _memoryCache[norm] ?? _repo.getCachedProfile(norm);
  }

  void requestProfile(String pubkey) {
    if (_disposed) return;
    final norm = pubkey.trim().toLowerCase();
    if (!isValidHex64(norm)) return;
    if (_inFlightPubKeys.contains(norm)) return;

    final lastFetch = _lastFetchedAt[norm];
    if (lastFetch != null && DateTime.now().difference(lastFetch) < cacheTtl) {
      return;
    }

    _pendingPubKeys.add(norm);
    _flushTimer ??= Timer(batchWindow, _flush);
  }

  void _flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_disposed || _pendingPubKeys.isEmpty) return;

    final batch = _pendingPubKeys.take(40).toList(growable: false);
    _pendingPubKeys.removeAll(batch);
    _inFlightPubKeys.addAll(batch);
    final now = DateTime.now();
    for (final pk in batch) {
      _lastFetchedAt[pk] = now;
    }

    if (_pendingPubKeys.isNotEmpty) {
      _flushTimer = Timer(batchWindow, _flush);
    }

    late final StreamSubscription<UserProfileEntity> sub;
    Timer? closeTimer;
    var closed = false;

    void closeBatch() {
      if (closed) return;
      closed = true;
      if (closeTimer != null) {
        _activeTimers.remove(closeTimer);
        closeTimer!.cancel();
        closeTimer = null;
      }
      _activeSubs.remove(sub);
      unawaited(sub.cancel());
      _inFlightPubKeys.removeAll(batch);
    }

    sub = _repo.watchProfiles(batch).listen(
      (profile) {
        if (_disposed) return;
        final pk = profile.pubKey.toLowerCase();
        _memoryCache[pk] = profile;
        if (!_updates.isClosed) _updates.add(profile);

        if (profile.nip05 != null && !profile.nip05Verified) {
          unawaited(
            _repo.verifyNip05(profile).then((verified) {
              if (!_disposed && verified.nip05Verified) {
                _memoryCache[pk] = verified;
                if (!_updates.isClosed) _updates.add(verified);
              }
            }).catchError((_) {}),
          );
        }
      },
      onError: (_) => closeBatch(),
      onDone: closeBatch,
    );

    if (!closed && !_disposed) {
      _activeSubs.add(sub);
      final timer = Timer(fetchTimeout, closeBatch);
      closeTimer = timer;
      _activeTimers.add(timer);
    }
  }

  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    _flushTimer = null;
    for (final timer in List<Timer>.from(_activeTimers)) {
      timer.cancel();
    }
    _activeTimers.clear();
    for (final sub in List<StreamSubscription<UserProfileEntity>>.from(
      _activeSubs,
    )) {
      unawaited(sub.cancel());
    }
    _activeSubs.clear();
    _updates.close();
  }
}

final profileBatchCoordinatorProvider = Provider<ProfileBatchCoordinator>((
  ref,
) {
  final coordinator = ProfileBatchCoordinator(
    ref.watch(profileRepositoryProvider),
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

/// Resolve metadados `kind: 0` de um autor com cache imediato + batching N→1.
final profileByPubKeyProvider = StreamProvider.autoDispose
    .family<UserProfileEntity?, String>((ref, pubkey) async* {
      final norm = pubkey.trim().toLowerCase();
      final coordinator = ref.watch(profileBatchCoordinatorProvider);
      final cached = coordinator.getImmediate(norm);
      yield cached;

      coordinator.requestProfile(norm);

      await for (final updated in coordinator.updates) {
        if (updated.pubKey.toLowerCase() == norm) {
          yield updated;
        }
      }
    });

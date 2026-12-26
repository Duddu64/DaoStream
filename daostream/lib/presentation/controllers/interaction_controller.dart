import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/mappers/work_mapper.dart';
import '../../data/repositories/interaction_repository.dart';
import '../../domain/entities/interaction.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/work.dart';
import '../../domain/repositories/interaction_repository.dart';
import 'auth_controller.dart';
import 'feed_controller.dart';
import 'library_controller.dart';

/// IDs de eventos apagados localmente via NIP-09 (`kind: 5`) para ocultação imediata.
class DeletedEventIdsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void markDeleted(String eventId) {
    final normalized = eventId.trim().toLowerCase();
    if (normalized.isEmpty || state.contains(normalized)) return;
    state = Set<String>.unmodifiable({...state, normalized});
  }
}

final deletedEventIdsProvider =
    NotifierProvider<DeletedEventIdsNotifier, Set<String>>(
      DeletedEventIdsNotifier.new,
    );

class _EventInteractionBucket {
  final Set<String> likeSenders = <String>{};
  final Set<String> repostSenders = <String>{};
  final Map<String, int> zapSatsByReceiptId = <String, int>{};

  bool add(InteractionEntity interaction) {
    switch (interaction.type) {
      case InteractionType.like:
        return likeSenders.add(interaction.senderPubKey.toLowerCase());
      case InteractionType.repost:
        return repostSenders.add(interaction.senderPubKey.toLowerCase());
      case InteractionType.zap:
        final sats = interaction.zapAmountSats ?? 0;
        if (sats > 0 && !zapSatsByReceiptId.containsKey(interaction.eventId)) {
          zapSatsByReceiptId[interaction.eventId] = sats;
          return true;
        }
        return false;
    }
  }

  InteractionSummary toSummary({String? currentUserPubKey}) {
    final totalSats = zapSatsByReceiptId.values.fold<int>(
      0,
      (sum, sats) => sum + sats,
    );
    return InteractionSummary(
      likesCount: likeSenders.length,
      repostsCount: repostSenders.length,
      zapsSatsTotal: totalSats,
      likedByCurrentUser:
          currentUserPubKey != null && likeSenders.contains(currentUserPubKey),
      repostedByCurrentUser:
          currentUserPubKey != null &&
          repostSenders.contains(currentUserPubKey),
    );
  }
}

/// Coordenador de *batching* para interações NIP-25/18/57:
/// agrupa até 30 `eventIds` pedidos pelos cards do Feed em **1 única subscription
/// `#e`** (fechada após 3.5s) com cache em memória (TTL 3 min).
class InteractionBatchCoordinator {
  final IInteractionRepository _repo;
  final Duration batchWindow;
  final Duration fetchTimeout;
  final Duration cacheTtl;

  final Map<String, _EventInteractionBucket> _buckets =
      <String, _EventInteractionBucket>{};
  final Map<String, DateTime> _lastFetchedAt = <String, DateTime>{};
  final Set<String> _pendingIds = <String>{};
  final Set<String> _inFlightIds = <String>{};
  final StreamController<String> _updatedEventIds =
      StreamController<String>.broadcast();
  final List<StreamSubscription<InteractionEntity>> _activeSubs = [];
  final Set<Timer> _activeTimers = <Timer>{};

  Timer? _flushTimer;
  bool _microtaskScheduled = false;
  bool _disposed = false;

  InteractionBatchCoordinator(
    this._repo, {
    this.batchWindow = const Duration(milliseconds: 120),
    this.fetchTimeout = const Duration(milliseconds: 3500),
    this.cacheTtl = const Duration(minutes: 3),
  });

  Stream<String> get updatedEventIds => _updatedEventIds.stream;

  InteractionSummary summaryFor(String eventId, {String? currentUserPubKey}) {
    final bucket = _buckets[eventId.trim().toLowerCase()];
    if (bucket == null) return const InteractionSummary();
    return bucket.toSummary(currentUserPubKey: currentUserPubKey);
  }

  void requestEvent(String eventId) {
    if (_disposed) return;
    final norm = eventId.trim().toLowerCase();
    if (!isValidHex64(norm)) return;
    if (_inFlightIds.contains(norm)) return;

    final lastFetch = _lastFetchedAt[norm];
    if (lastFetch != null && DateTime.now().difference(lastFetch) < cacheTtl) {
      return;
    }

    _pendingIds.add(norm);
    if (_repo is! InteractionRepository || batchWindow == Duration.zero) {
      if (!_microtaskScheduled) {
        _microtaskScheduled = true;
        Future<void>.microtask(_flush);
      }
      return;
    }
    _flushTimer ??= Timer(batchWindow, _flush);
  }

  void _flush() {
    _microtaskScheduled = false;
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_disposed || _pendingIds.isEmpty) return;

    final batch = _pendingIds.take(30).toList(growable: false);
    _pendingIds.removeAll(batch);
    _inFlightIds.addAll(batch);
    final now = DateTime.now();
    for (final id in batch) {
      _lastFetchedAt[id] = now;
    }

    if (_pendingIds.isNotEmpty) {
      if (_repo is! InteractionRepository || batchWindow == Duration.zero) {
        if (!_microtaskScheduled) {
          _microtaskScheduled = true;
          Future<void>.microtask(_flush);
        }
      } else {
        _flushTimer = Timer(batchWindow, _flush);
      }
    }

    final repo = _repo;
    if (repo is InteractionRepository) {
      _listenStream(repo.watchInteractionsBatch(batch), batch);
    } else {
      // Compatibilidade com mocks customizados em testes unitários.
      for (final id in batch) {
        _listenStream(repo.watchInteractions(targetEventId: id), [id]);
      }
    }
  }

  void _listenStream(
    Stream<InteractionEntity> stream,
    List<String> trackedIds,
  ) {
    late final StreamSubscription<InteractionEntity> sub;
    Timer? closeTimer;
    var closed = false;

    void finish() {
      if (closed) return;
      closed = true;
      if (closeTimer != null) {
        _activeTimers.remove(closeTimer);
        closeTimer!.cancel();
        closeTimer = null;
      }
      _activeSubs.remove(sub);
      unawaited(sub.cancel());
      _inFlightIds.removeAll(trackedIds);
    }

    sub = stream.listen(
      (interaction) {
        if (_disposed) return;
        final targetId = interaction.targetEventId?.trim().toLowerCase();
        if (targetId == null || !isValidHex64(targetId)) return;
        final bucket = _buckets.putIfAbsent(
          targetId,
          _EventInteractionBucket.new,
        );
        if (bucket.add(interaction) && !_updatedEventIds.isClosed) {
          _updatedEventIds.add(targetId);
        }
      },
      onError: (_) => finish(),
      onDone: finish,
    );

    if (!closed && !_disposed) {
      _activeSubs.add(sub);
      final timer = Timer(fetchTimeout, finish);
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
    for (final sub in List<StreamSubscription<InteractionEntity>>.from(
      _activeSubs,
    )) {
      unawaited(sub.cancel());
    }
    _activeSubs.clear();
    _updatedEventIds.close();
  }
}

final interactionBatchCoordinatorProvider =
    Provider<InteractionBatchCoordinator>((ref) {
      final coordinator = InteractionBatchCoordinator(
        ref.watch(interactionRepositoryProvider),
      );
      ref.onDispose(coordinator.dispose);
      return coordinator;
    });

/// Agrega contadores reais (NIP-25 curtidas, NIP-18 reposts e NIP-57 zaps)
/// com *batching* N→1 e cache em memória para não saturar relays.
final postInteractionSummaryProvider = StreamProvider.autoDispose
    .family<InteractionSummary, String>((ref, eventId) async* {
      final normalizedId = eventId.trim().toLowerCase();
      if (!isValidHex64(normalizedId)) {
        yield const InteractionSummary();
        return;
      }

      final currentPubKey = ref
          .watch(authControllerProvider)
          .value
          ?.pubKeyHex
          ?.toLowerCase();
      final coordinator = ref.watch(interactionBatchCoordinatorProvider);

      yield coordinator.summaryFor(
        normalizedId,
        currentUserPubKey: currentPubKey,
      );

      coordinator.requestEvent(normalizedId);

      await for (final updatedId in coordinator.updatedEventIds) {
        if (updatedId == normalizedId) {
          yield coordinator.summaryFor(
            normalizedId,
            currentUserPubKey: currentPubKey,
          );
        }
      }
    });

/// Resolve uma [WorkEntity] a partir de sua coordenada `a` (`35001:pubkey:d`):
/// se já existir no cache SQLite/biblioteca, retorna imediatamente sem abrir REQ;
/// em *cache miss*, consulta os relays e fecha a subscription no 1º resultado ou após 4s.
final workByCoordinateProvider = StreamProvider.autoDispose
    .family<WorkEntity?, AddressableCoordinate>((ref, coord) async* {
      final localStore = ref.watch(localEventStoreProvider);
      final cached =
          localStore.getWork(coord) ??
          ref.read(libraryControllerProvider).findWorkByCoordinate(coord);
      if (cached != null) {
        yield cached;
        return;
      }

      try {
        final dataSource = ref.watch(nostrDataSourceProvider);
        await dataSource.initRelays();
        final mapper = WorkMapper(keyRing: ref.read(catalogKeyRingProvider));

        final stream = dataSource
            .subscribeFilters([
              NostrFilter(
                kinds: [coord.kind],
                authors: [coord.pubkey],
                additionalFilters: <String, dynamic>{
                  '#d': [coord.identifier],
                },
                limit: 1,
              ),
            ])
            .timeout(const Duration(seconds: 4));

        await for (final event in stream) {
          localStore.upsertEvent(event);
          final parsed = mapper.tryFromNostrEvent(event);
          if (parsed != null) {
            yield parsed;
            return;
          }
        }
      } catch (_) {
        yield null;
      }
    });

/// Stream acumulada de respostas NIP-10 (`kind: 1`) de uma thread a partir do [rootEventId].
final postThreadRepliesProvider = StreamProvider.autoDispose
    .family<List<PostEntity>, String>((ref, rootEventId) async* {
      final feedRepo = ref.watch(feedRepositoryProvider);
      final mutedPubKeys = ref.watch(mutedPubKeysProvider);
      final deletedIds = ref.watch(deletedEventIdsProvider);

      final activeMuteList = mutedPubKeys.isEmpty
          ? null
          : MuteListEntity(
              ownerPubKey: '',
              mutedPubKeys: mutedPubKeys,
              updatedAt: DateTime.now().toUtc(),
            );

      final byId = <String, PostEntity>{};
      yield const <PostEntity>[];

      await for (final reply in feedRepo.listenToThreadReplies(
        rootEventId,
        activeMuteList: activeMuteList,
      )) {
        if (deletedIds.contains(reply.id.toLowerCase())) continue;
        byId[reply.id] = reply;
        final sorted = byId.values.toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        yield List<PostEntity>.unmodifiable(sorted);
      }
    });

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/mappers/work_mapper.dart';
import '../../domain/entities/interaction.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/work.dart';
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

/// Agrega contadores reais ao vivo (NIP-25 curtidas, NIP-18 reposts e NIP-57 zaps)
/// para um evento específico (`eventId`).
final postInteractionSummaryProvider = StreamProvider.autoDispose
    .family<InteractionSummary, String>((ref, eventId) async* {
      final normalizedId = eventId.trim().toLowerCase();
      if (!isValidHex64(normalizedId)) {
        yield const InteractionSummary();
        return;
      }

      yield const InteractionSummary();

      final currentPubKey = ref
          .watch(authControllerProvider)
          .value
          ?.pubKeyHex
          ?.toLowerCase();
      final repo = ref.watch(interactionRepositoryProvider);

      final likeSenders = <String>{};
      final repostSenders = <String>{};
      final zapSatsByReceiptId = <String, int>{};

      try {
        await for (final interaction in repo.watchInteractions(
          targetEventId: normalizedId,
        )) {
          var changed = false;
          switch (interaction.type) {
            case InteractionType.like:
              changed = likeSenders.add(interaction.senderPubKey.toLowerCase());
              break;
            case InteractionType.repost:
              changed = repostSenders.add(
                interaction.senderPubKey.toLowerCase(),
              );
              break;
            case InteractionType.zap:
              final sats = interaction.zapAmountSats ?? 0;
              if (sats > 0 &&
                  !zapSatsByReceiptId.containsKey(interaction.eventId)) {
                zapSatsByReceiptId[interaction.eventId] = sats;
                changed = true;
              }
              break;
          }

          if (!changed) continue;
          final totalSats = zapSatsByReceiptId.values.fold<int>(
            0,
            (sum, sats) => sum + sats,
          );
          yield InteractionSummary(
            likesCount: likeSenders.length,
            repostsCount: repostSenders.length,
            zapsSatsTotal: totalSats,
            likedByCurrentUser:
                currentPubKey != null && likeSenders.contains(currentPubKey),
            repostedByCurrentUser:
                currentPubKey != null && repostSenders.contains(currentPubKey),
          );
        }
      } catch (_) {
        // Relays offline/indisponíveis mantêm o último snapshot sem quebrar o PostCard.
      }
    });

/// Resolve uma [WorkEntity] a partir de sua coordenada `a` (`35001:pubkey:d`),
/// consultando cache local/biblioteca primeiro e buscando nos relays sob demanda.
final workByCoordinateProvider = StreamProvider.autoDispose
    .family<WorkEntity?, AddressableCoordinate>((ref, coord) async* {
      final localStore = ref.watch(localEventStoreProvider);
      final cached =
          localStore.getWork(coord) ??
          ref.read(libraryControllerProvider).findWorkByCoordinate(coord);
      if (cached != null) {
        yield cached;
      }

      try {
        final dataSource = ref.watch(nostrDataSourceProvider);
        await dataSource.initRelays();
        final mapper = WorkMapper();

        await for (final event in dataSource.subscribeFilters([
          NostrFilter(
            kinds: [coord.kind],
            authors: [coord.pubkey],
            additionalFilters: <String, dynamic>{
              '#d': [coord.identifier],
            },
            limit: 1,
          ),
        ])) {
          localStore.upsertEvent(event);
          final parsed = mapper.tryFromNostrEvent(event);
          if (parsed != null) {
            yield parsed;
          }
        }
      } catch (_) {
        if (cached == null) yield null;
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

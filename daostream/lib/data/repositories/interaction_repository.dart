import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/interaction.dart';
import '../../domain/repositories/interaction_repository.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/interaction_mapper.dart';

class InteractionRepository implements IInteractionRepository {
  final INostrDataSource _nostrDataSource;
  final InteractionMapper _mapper;

  InteractionRepository({
    required INostrDataSource nostrDataSource,
    InteractionMapper? mapper,
  }) : _nostrDataSource = nostrDataSource,
       _mapper = mapper ?? InteractionMapper();

  @override
  Stream<InteractionEntity> watchInteractions({
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
  }) async* {
    if (targetEventId == null && targetCoordinate == null) return;

    await _nostrDataSource.initRelays();

    final filter = NostrFilter(
      kinds: const [
        NostrKinds.reaction,
        NostrKinds.repost,
        NostrKinds.genericRepost,
        NostrKinds.zapReceipt,
      ],
      e: targetEventId != null ? [targetEventId.toLowerCase()] : null,
      a: targetCoordinate != null ? [targetCoordinate.toTagValue()] : null,
      limit: 200,
    );

    await for (final event in _nostrDataSource.subscribeFilters([filter])) {
      final parsed = _mapper.tryFromNostrEvent(event);
      if (parsed != null) yield parsed;
    }
  }

  /// Consulta em lote (1 único `REQ`) interações NIP-25/18/57 para múltiplos
  /// `eventIds` simultaneamente, eliminando explosão N+1 de subscriptions no Feed.
  Stream<InteractionEntity> watchInteractionsBatch(
    List<String> targetEventIds,
  ) async* {
    final normalized = targetEventIds
        .map((id) => id.trim().toLowerCase())
        .where(isValidHex64)
        .toSet()
        .toList(growable: false);
    if (normalized.isEmpty) return;

    await _nostrDataSource.initRelays();
    final filter = NostrFilter(
      kinds: const [
        NostrKinds.reaction,
        NostrKinds.repost,
        NostrKinds.genericRepost,
        NostrKinds.zapReceipt,
      ],
      e: normalized,
      limit: (normalized.length * 16).clamp(60, 400),
    );

    await for (final event in _nostrDataSource.subscribeFilters([filter])) {
      final parsed = _mapper.tryFromNostrEvent(event);
      if (parsed != null) yield parsed;
    }
  }

  @override
  Future<InteractionEntity> publishReaction({
    String? targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int? targetKind,
    String reactionContent = '+',
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.reaction,
      content: reactionContent,
      tags: _mapper.buildReactionTags(
        targetEventId: targetEventId,
        targetPubKey: targetPubKey,
        targetCoordinate: targetCoordinate,
        targetKind: targetKind,
      ),
      signer: signer,
    );
    return _mapper.tryFromNostrEvent(event) ??
        InteractionEntity(
          eventId: event.id ?? '',
          targetEventId: targetEventId,
          targetCoordinate: targetCoordinate,
          targetKind: targetKind,
          senderPubKey: event.pubkey.toLowerCase(),
          type: InteractionType.like,
          content: reactionContent,
          createdAt: event.createdAt?.toUtc() ?? DateTime.now().toUtc(),
        );
  }

  @override
  Future<InteractionEntity> publishRepost({
    required String targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int targetKind = NostrKinds.shortTextNote,
    required NostrSigner signer,
  }) async {
    final kind = targetKind == NostrKinds.shortTextNote
        ? NostrKinds.repost
        : NostrKinds.genericRepost;
    final event = await _nostrDataSource.publishEvent(
      kind: kind,
      content: '',
      tags: _mapper.buildRepostTags(
        targetEventId: targetEventId,
        targetPubKey: targetPubKey,
        targetCoordinate: targetCoordinate,
        targetKind: targetKind,
      ),
      signer: signer,
    );
    return _mapper.tryFromNostrEvent(event) ??
        InteractionEntity(
          eventId: event.id ?? '',
          targetEventId: targetEventId,
          targetCoordinate: targetCoordinate,
          targetKind: targetKind,
          senderPubKey: event.pubkey.toLowerCase(),
          type: InteractionType.repost,
          content: '',
          createdAt: event.createdAt?.toUtc() ?? DateTime.now().toUtc(),
        );
  }
}

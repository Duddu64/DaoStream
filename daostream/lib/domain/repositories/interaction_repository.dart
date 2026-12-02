import '../../core/nostr/nostr_parsers.dart';
import '../entities/interaction.dart';
import '../services/nostr_signer.dart';

abstract interface class IInteractionRepository {
  Stream<InteractionEntity> watchInteractions({
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
  });

  Future<InteractionEntity> publishReaction({
    String? targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int? targetKind,
    String reactionContent = '+',
    required NostrSigner signer,
  });

  Future<InteractionEntity> publishRepost({
    required String targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int targetKind = 1,
    required NostrSigner signer,
  });
}

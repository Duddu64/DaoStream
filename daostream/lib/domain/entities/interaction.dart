import '../../core/nostr/nostr_parsers.dart';

enum InteractionType { like, repost, zap }

class InteractionEntity {
  final String eventId;
  final String? targetEventId;
  final AddressableCoordinate? targetCoordinate;
  final int? targetKind;
  final String senderPubKey;
  final InteractionType type;
  final String content; // Ex.: '+', '❤️', '🔥'
  final int? zapAmountSats;
  final DateTime createdAt;

  const InteractionEntity({
    required this.eventId,
    this.targetEventId,
    this.targetCoordinate,
    this.targetKind,
    required this.senderPubKey,
    required this.type,
    this.content = '+',
    this.zapAmountSats,
    required this.createdAt,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InteractionEntity && eventId == other.eventId;

  @override
  int get hashCode => eventId.hashCode;
}

class InteractionSummary {
  final int likesCount;
  final int repostsCount;
  final int zapsSatsTotal;
  final bool likedByCurrentUser;
  final bool repostedByCurrentUser;

  const InteractionSummary({
    this.likesCount = 0,
    this.repostsCount = 0,
    this.zapsSatsTotal = 0,
    this.likedByCurrentUser = false,
    this.repostedByCurrentUser = false,
  });
}

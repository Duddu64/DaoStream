import '../../core/nostr/nostr_parsers.dart';

enum NotificationType { reply, mention, reaction, repost, zap }

/// Notificação social recebida pela identidade NOSTR autenticada:
/// - Respostas NIP-10 (`kind: 1`) e NIP-22 (`kind: 1111`);
/// - Menções `#p` (`kind: 1`);
/// - Curtidas NIP-25 (`kind: 7`);
/// - Reposts NIP-18 (`kind: 6`/`16`);
/// - Zaps NIP-57 (`kind: 9735` validados).
class AppNotificationEntity {
  final String id;
  final NotificationType type;
  final String actorPubKey;
  final String content;
  final String? targetEventId;
  final AddressableCoordinate? targetCoordinate;
  final int? zapAmountSats;
  final DateTime createdAt;

  const AppNotificationEntity({
    required this.id,
    required this.type,
    required this.actorPubKey,
    this.content = '',
    this.targetEventId,
    this.targetCoordinate,
    this.zapAmountSats,
    required this.createdAt,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppNotificationEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

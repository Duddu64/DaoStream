/// Mensagem direta privada decifrada segundo NIP-17 (Rumor `kind: 14`).
class DirectMessageEntity {
  final String id;
  final String senderPubKey;
  final String recipientPubKey;
  final String content;
  final String? subject;
  final DateTime createdAt;

  const DirectMessageEntity({
    required this.id,
    required this.senderPubKey,
    required this.recipientPubKey,
    required this.content,
    this.subject,
    required this.createdAt,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DirectMessageEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

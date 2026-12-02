import '../../core/nostr/nostr_parsers.dart';

/// Comentário em obra ou capítulo segundo NIP-22 (`kind: 1111`) + NIP-36 spoilers.
class ChapterCommentEntity {
  final String id;
  final String authorPubKey;
  final AddressableCoordinate rootAddress;
  final int rootKind;
  final String? parentEventId;
  final String content;
  final String? spoilerWarning;
  final DateTime createdAt;

  const ChapterCommentEntity({
    required this.id,
    required this.authorPubKey,
    required this.rootAddress,
    required this.rootKind,
    this.parentEventId,
    required this.content,
    this.spoilerWarning,
    required this.createdAt,
  });

  bool get hasSpoilerWarning =>
      spoilerWarning != null && spoilerWarning!.trim().isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChapterCommentEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

import '../../core/nostr/nostr_parsers.dart';
import 'tag.dart';

class PostEntity {
  final String id; // Hash SHA-256 do evento
  final String authorPubKey;
  final String content;
  final DateTime createdAt;
  final String? rootEventId;
  final String? replyToEventId;
  final AddressableCoordinate? referencedWorkCoordinate;
  final String? spoilerWarning; // NIP-36 content-warning
  final List<TagEntity> tags;

  const PostEntity({
    required this.id,
    required this.authorPubKey,
    required this.content,
    required this.createdAt,
    this.rootEventId,
    this.replyToEventId,
    this.referencedWorkCoordinate,
    this.spoilerWarning,
    required this.tags,
  });

  /// Compatibilidade: retorna o identificador `d` da obra referenciada, se houver.
  String? get referencedManhuaId => referencedWorkCoordinate?.identifier;

  bool get hasSpoilerWarning =>
      spoilerWarning != null && spoilerWarning!.trim().isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is PostEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

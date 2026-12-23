import '../../core/nostr/nostr_parsers.dart';
import 'tag.dart';
import 'work.dart';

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
  final List<MediaAsset> media;
  final List<String> mentionedPubKeys;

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
    this.media = const <MediaAsset>[],
    this.mentionedPubKeys = const <String>[],
  });

  /// Compatibilidade: retorna o identificador `d` da obra referenciada, se houver.
  String? get referencedManhuaId => referencedWorkCoordinate?.identifier;

  bool get hasSpoilerWarning =>
      spoilerWarning != null && spoilerWarning!.trim().isNotEmpty;

  /// Imagens anexadas ao post (via `imeta` NIP-92 ou URLs HTTPS detectadas).
  List<MediaAsset> get imageMedia => media
      .where(
        (m) =>
            m.mimeType == null ||
            !m.mimeType!.trim().toLowerCase().startsWith('video/'),
      )
      .toList(growable: false);

  bool get hasImages => imageMedia.isNotEmpty;

  /// Vídeos anexados ao post (via `imeta` NIP-92 com MIME `video/*`).
  List<MediaAsset> get videoMedia => media
      .where(
        (m) =>
            m.mimeType != null &&
            m.mimeType!.trim().toLowerCase().startsWith('video/'),
      )
      .toList(growable: false);

  bool get hasVideos => videoMedia.isNotEmpty;

  /// Texto limpo removendo URLs soltas de imagens já renderizadas no carrossel.
  String get displayContent {
    if (media.isEmpty) return content;
    var cleaned = content;
    for (final asset in media) {
      if (asset.url.isNotEmpty) {
        cleaned = cleaned.replaceAll(asset.url, '');
      }
    }
    return cleaned.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is PostEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

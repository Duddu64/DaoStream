import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import 'tag.dart';

/// Vídeo publicado na rede NOSTR segundo **NIP-71**:
/// - `kind: 22` (`shortVideo`): vídeos curtos verticais (Clipes / Reels até 60s);
/// - `kind: 21` (`video`): vídeos horizontais / reviews / análises.
class VideoPostEntity {
  final String id;
  final int kind;
  final String authorPubKey;
  final String title;
  final String description;
  final String videoUrl;
  final String mimeType;
  final String? sha256;
  final String? posterUrl;
  final int? durationSeconds;
  final int? width;
  final int? height;
  final List<String> fallbackUrls;
  final List<TagEntity> tags;
  final AddressableCoordinate? referencedWorkCoordinate;
  final String? spoilerWarning;
  final DateTime createdAt;

  const VideoPostEntity({
    required this.id,
    this.kind = NostrKinds.shortVideo,
    required this.authorPubKey,
    required this.title,
    this.description = '',
    required this.videoUrl,
    this.mimeType = 'video/mp4',
    this.sha256,
    this.posterUrl,
    this.durationSeconds,
    this.width,
    this.height,
    this.fallbackUrls = const <String>[],
    this.tags = const <TagEntity>[],
    this.referencedWorkCoordinate,
    this.spoilerWarning,
    required this.createdAt,
  });

  bool get isShortVertical => kind == NostrKinds.shortVideo;
  bool get hasSpoilerWarning =>
      spoilerWarning != null && spoilerWarning!.trim().isNotEmpty;

  String get formattedDuration {
    final sec = durationSeconds;
    if (sec == null || sec <= 0) return '';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is VideoPostEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

/// Comentário **NIP-22 (`kind: 1111`)** vinculado a um vídeo/clipe NIP-71.
class VideoCommentEntity {
  final String id;
  final String videoEventId;
  final String authorPubKey;
  final String content;
  final DateTime createdAt;

  const VideoCommentEntity({
    required this.id,
    required this.videoEventId,
    required this.authorPubKey,
    required this.content,
    required this.createdAt,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is VideoCommentEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

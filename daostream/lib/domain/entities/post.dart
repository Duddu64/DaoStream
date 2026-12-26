import '../../core/nostr/nostr_parsers.dart';
import 'tag.dart';
import 'work.dart';

/// Opção individual de uma enquete NOSTR (NIP-88 tag `["option", id, label]`).
class PollOption {
  final String id;
  final String label;

  const PollOption({required this.id, required this.label});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PollOption && id == other.id && label == other.label;

  @override
  int get hashCode => Object.hash(id, label);
}

/// Definição de enquete anexada a um post (`kind: 1` com tags NIP-88 ou `kind: 1068`).
class PollSpec {
  final List<PollOption> options;
  final DateTime? endsAt;

  const PollSpec({required this.options, this.endsAt});

  bool get isEnded =>
      endsAt != null && DateTime.now().toUtc().isAfter(endsAt!.toUtc());

  bool get isValid => options.length >= 2;
}

class PostEntity {
  final String id; // Hash SHA-256 do evento
  final String authorPubKey;
  final String content;
  final DateTime createdAt;
  final String? rootEventId;
  final String? replyToEventId;
  final String? quotedEventId; // NIP-18 `q` tag ou referência inline
  final AddressableCoordinate? referencedWorkCoordinate;
  final String? spoilerWarning; // NIP-36 content-warning
  final List<TagEntity> tags;
  final List<MediaAsset> media;
  final List<String> mentionedPubKeys;
  final PollSpec? poll;

  const PostEntity({
    required this.id,
    required this.authorPubKey,
    required this.content,
    required this.createdAt,
    this.rootEventId,
    this.replyToEventId,
    this.quotedEventId,
    this.referencedWorkCoordinate,
    this.spoilerWarning,
    required this.tags,
    this.media = const <MediaAsset>[],
    this.mentionedPubKeys = const <String>[],
    this.poll,
  });

  /// Compatibilidade: retorna o identificador `d` da obra referenciada, se houver.
  String? get referencedManhuaId => referencedWorkCoordinate?.identifier;

  bool get hasSpoilerWarning =>
      spoilerWarning != null && spoilerWarning!.trim().isNotEmpty;

  bool get hasQuote =>
      quotedEventId != null && isValidHex64(quotedEventId);

  bool get hasPoll => poll != null && poll!.isValid;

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

  /// Texto limpo removendo URLs soltas de imagens já renderizadas no carrossel
  /// e referências `nostr:note1.../nevent1...` já exibidas no cartão citado.
  String get displayContent {
    var cleaned = content;
    for (final asset in media) {
      if (asset.url.isNotEmpty) {
        cleaned = cleaned.replaceAll(asset.url, '');
      }
    }
    if (hasQuote) {
      cleaned = cleaned.replaceAll(
        RegExp(
          r'nostr:(?:note1|nevent1)[0-9a-z]+',
          caseSensitive: false,
        ),
        '',
      );
    }
    return cleaned.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is PostEntity && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

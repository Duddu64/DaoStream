import '../../core/nostr/nostr_parsers.dart';
import 'genre.dart';

enum WorkType { manga, manhwa, manhua, webtoon, oneshot }

enum ReadingDirection { vertical, rtl, ltr }

enum WorkStatus { ongoing, completed, hiatus, cancelled }

enum ContentRating { safe, suggestive, nsfw }

/// Asset de mídia estruturado segundo NIP-92 (`imeta`) + Blossom (SHA-256 `x`).
class MediaAsset {
  final String url;
  final String? mimeType;
  final String? sha256;
  final int? width;
  final int? height;
  final String? blurhash;
  final List<String> fallbackUrls;
  final String? localFilePath;

  const MediaAsset({
    required this.url,
    this.mimeType,
    this.sha256,
    this.width,
    this.height,
    this.blurhash,
    this.fallbackUrls = const [],
    this.localFilePath,
  });

  bool get isLocalFile =>
      localFilePath != null && localFilePath!.trim().isNotEmpty;

  double? get aspectRatio =>
      (width != null && height != null && height! > 0)
      ? width! / height!
      : null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaAsset &&
          url == other.url &&
          sha256 == other.sha256 &&
          mimeType == other.mimeType &&
          width == other.width &&
          height == other.height &&
          localFilePath == other.localFilePath;

  @override
  int get hashCode =>
      Object.hash(url, sha256, mimeType, width, height, localFilePath);
}

class AltTitle {
  final String title;
  final String? language;

  const AltTitle({required this.title, this.language});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AltTitle && title == other.title && language == other.language;

  @override
  int get hashCode => Object.hash(title, language);
}

class CreatorCredit {
  final String name;
  final String? pubkey;

  const CreatorCredit({required this.name, this.pubkey});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CreatorCredit && name == other.name && pubkey == other.pubkey;

  @override
  int get hashCode => Object.hash(name, pubkey);
}

/// Identificador externo interoperável (NIP-73 `i` tag), ex.: `anilist:105398`.
class ExternalId {
  final String provider;
  final String value;

  const ExternalId({required this.provider, required this.value});

  String toTagValue() => '$provider:$value';

  static ExternalId? tryParse(String raw) {
    final idx = raw.indexOf(':');
    if (idx <= 0 || idx >= raw.length - 1) return null;
    final provider = raw.substring(0, idx).trim().toLowerCase();
    final value = raw.substring(idx + 1).trim();
    if (provider.isEmpty || value.isEmpty) return null;
    return ExternalId(provider: provider, value: value);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExternalId && provider == other.provider && value == other.value;

  @override
  int get hashCode => Object.hash(provider, value);

  @override
  String toString() => toTagValue();
}

/// Entidade principal de obra (mangá, manhwa, manhua, webtoon ou oneshot) — `kind: 35001`.
class WorkEntity {
  final String id;
  final AddressableCoordinate coordinate;
  final String creatorPubKey;
  final String title;
  final List<AltTitle> altTitles;
  final WorkType workType;
  final ReadingDirection readingDirection;
  final WorkStatus status;
  final ContentRating contentRating;
  final String? originalLanguage;
  final int? releaseYear;
  final List<CreatorCredit> authors;
  final List<CreatorCredit> artists;
  final String summary;
  final String extendedSynopsis;
  final MediaAsset? cover;
  final List<GenreEntity> genres;
  final List<String> freeTags;
  final List<ExternalId> externalIds;
  final List<String> officialLinks;
  final String? contentWarning;
  final DateTime updatedAt;

  const WorkEntity({
    required this.id,
    required this.coordinate,
    required this.creatorPubKey,
    required this.title,
    this.altTitles = const [],
    this.workType = WorkType.manhua,
    this.readingDirection = ReadingDirection.vertical,
    this.status = WorkStatus.ongoing,
    this.contentRating = ContentRating.safe,
    this.originalLanguage,
    this.releaseYear,
    this.authors = const [],
    this.artists = const [],
    this.summary = '',
    this.extendedSynopsis = '',
    this.cover,
    this.genres = const [],
    this.freeTags = const [],
    this.externalIds = const [],
    this.officialLinks = const [],
    this.contentWarning,
    required this.updatedAt,
  });

  String get coverUrl => cover?.url ?? '';

  String get canonicalKey => coordinate.toTagValue();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkEntity && canonicalKey == other.canonicalKey;

  @override
  int get hashCode => canonicalKey.hashCode;
}

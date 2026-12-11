import '../../core/nostr/nostr_parsers.dart';
import 'work.dart';

enum ChapterSourceType { creatorOriginal, officialLink, communityScanlation }

/// Capítulo addressable (`kind: 35002`) vinculado a uma [WorkEntity] (`kind: 35001`).
class ChapterEntity {
  final String id;
  final AddressableCoordinate coordinate;
  final AddressableCoordinate workCoordinate;
  final String publisherPubKey;
  final String? volume;
  final String chapterNumberRaw; // Preserva formatos como "10.5", "0", "Extra"
  final double chapterNumber; // Chave numérica de ordenação
  final String title;
  final String language;
  final ChapterSourceType sourceType;
  final String? groupName;
  final String? groupPubKey;
  final String? externalUrl; // Link oficial quando não hospeda páginas
  final List<ExternalId> externalIds; // ex.: mangadex:<chapter_uuid> (NIP-73)
  final List<MediaAsset> pages;
  final String? releaseNotes;
  final String? spoilerWarning;
  final DateTime publishedAt;

  const ChapterEntity({
    required this.id,
    required this.coordinate,
    required this.workCoordinate,
    required this.publisherPubKey,
    this.volume,
    required this.chapterNumberRaw,
    required this.chapterNumber,
    required this.title,
    this.language = 'pt-BR',
    this.sourceType = ChapterSourceType.creatorOriginal,
    this.groupName,
    this.groupPubKey,
    this.externalUrl,
    this.externalIds = const [],
    this.pages = const [],
    this.releaseNotes,
    this.spoilerWarning,
    required this.publishedAt,
  });

  String get manhuaId => workCoordinate.identifier;

  List<String> get pageUrls =>
      pages.map((p) => p.url).toList(growable: false);

  bool get isExternalOnly => pages.isEmpty && externalUrl != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChapterEntity && coordinate == other.coordinate;

  @override
  int get hashCode => coordinate.hashCode;
}

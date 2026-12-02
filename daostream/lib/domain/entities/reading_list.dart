import '../../core/nostr/nostr_parsers.dart';
import 'work.dart';

enum ReadingListCategory {
  reading('daostream:reading', 'Lendo agora'),
  planToRead('daostream:plan_to_read', 'Pretendo ler'),
  completed('daostream:completed', 'Concluídos'),
  onHold('daostream:on_hold', 'Em pausa'),
  dropped('daostream:dropped', 'Abandonados'),
  favorites('daostream:favorites', 'Favoritos'),
  custom('', 'Lista personalizada');

  final String reservedDTag;
  final String defaultTitle;

  const ReadingListCategory(this.reservedDTag, this.defaultTitle);

  static ReadingListCategory fromDTag(String dTag) {
    for (final cat in ReadingListCategory.values) {
      if (cat != custom && cat.reservedDTag == dTag) return cat;
    }
    return custom;
  }
}

/// Lista de leitura interoperável segundo NIP-51 Bookmark Sets (`kind: 30003`).
class ReadingListEntity {
  final String id;
  final AddressableCoordinate coordinate;
  final String ownerPubKey;
  final String dTag;
  final ReadingListCategory category;
  final String title;
  final String description;
  final List<AddressableCoordinate> workCoordinates;
  final List<ExternalId> externalIds;
  final DateTime updatedAt;

  const ReadingListEntity({
    required this.id,
    required this.coordinate,
    required this.ownerPubKey,
    required this.dTag,
    required this.category,
    required this.title,
    this.description = '',
    this.workCoordinates = const [],
    this.externalIds = const [],
    required this.updatedAt,
  });

  bool containsWork(AddressableCoordinate workCoord) =>
      workCoordinates.contains(workCoord);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReadingListEntity && coordinate == other.coordinate;

  @override
  int get hashCode => coordinate.hashCode;
}

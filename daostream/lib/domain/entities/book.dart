import '../../core/nostr/nostr_parsers.dart';
import 'genre.dart';

class ManhuaEntity {
  final String id;
  final AddressableCoordinate? coordinate;
  final String creatorPubKey;
  final String title;
  final String description;
  final String coverUrl;
  final String status; // 'ongoing', 'completed', 'hiatus', 'cancelled'
  final DateTime updatedAt;
  final List<GenreEntity> genres;

  const ManhuaEntity({
    required this.id,
    this.coordinate,
    required this.creatorPubKey,
    required this.title,
    required this.description,
    required this.coverUrl,
    required this.status,
    required this.updatedAt,
    required this.genres,
  });

  String get canonicalKey => coordinate?.toTagValue() ?? '$creatorPubKey:$id';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ManhuaEntity && canonicalKey == other.canonicalKey;

  @override
  int get hashCode => canonicalKey.hashCode;
}

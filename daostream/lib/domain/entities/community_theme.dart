import '../../core/nostr/nostr_parsers.dart';
import '../../presentation/theme/theme_factory.dart';

/// Tema comunitário publicado na rede NOSTR (`kind: 35004` — `daostream.theme.v1`).
class CommunityThemeEntity {
  final String id; // tag `d` (slug determinístico do tema)
  final String eventId; // ID hex de 64 chars do evento NOSTR
  final AddressableCoordinate coordinate;
  final String authorPubKey;
  final String name;
  final String description;
  final DaoThemeConfig config;
  final List<String> tags;
  final DateTime createdAt;

  const CommunityThemeEntity({
    required this.id,
    required this.eventId,
    required this.coordinate,
    required this.authorPubKey,
    required this.name,
    this.description = '',
    required this.config,
    this.tags = const [],
    required this.createdAt,
  });

  String get canonicalKey => coordinate.toTagValue();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CommunityThemeEntity &&
          coordinate == other.coordinate &&
          eventId == other.eventId;

  @override
  int get hashCode => Object.hash(coordinate, eventId);
}

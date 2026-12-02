import '../../core/nostr/nostr_parsers.dart';
import 'work.dart';

enum ReviewVerdict { recommended, mixed, notRecommended }

/// Avaliação e review editável (1 por usuário/obra) — `kind: 35003`.
class ReviewEntity {
  final String id;
  final AddressableCoordinate coordinate;
  final AddressableCoordinate? workCoordinate;
  final List<ExternalId> externalIds;
  final String authorPubKey;
  final double rating; // Ex.: 8.5
  final double ratingScale; // Padrão: 10.0
  final ReviewVerdict? verdict;
  final String content;
  final String? spoilerWarning;
  final DateTime createdAt;

  const ReviewEntity({
    required this.id,
    required this.coordinate,
    this.workCoordinate,
    this.externalIds = const [],
    required this.authorPubKey,
    required this.rating,
    this.ratingScale = 10.0,
    this.verdict,
    required this.content,
    this.spoilerWarning,
    required this.createdAt,
  });

  double get normalizedScore10 =>
      ratingScale > 0 ? (rating / ratingScale) * 10.0 : 0.0;

  bool get hasSpoilerWarning =>
      spoilerWarning != null && spoilerWarning!.trim().isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReviewEntity && coordinate == other.coordinate;

  @override
  int get hashCode => coordinate.hashCode;
}

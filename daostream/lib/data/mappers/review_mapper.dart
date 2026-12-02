import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/work.dart';

/// Mapper bidirecional para reviews editáveis (`kind: 35003` — `daostream.review.v1`).
class ReviewMapper {
  ReviewEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    if (id == null ||
        createdAt == null ||
        event.kind != NostrKinds.daoStreamReview ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    var dTag = '';
    AddressableCoordinate? workCoordinate;
    final externalIds = <ExternalId>[];
    double? rating;
    var ratingScale = 10.0;
    ReviewVerdict? verdict;
    String? spoilerWarning;

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final value = tag.length > 1 ? tag[1].trim() : '';

      switch (key) {
        case 'd':
          if (value.isNotEmpty) dTag = value;
          break;
        case 'a':
          if (workCoordinate == null && value.isNotEmpty) {
            final coord = AddressableCoordinate.tryParse(value);
            if (coord != null && coord.kind == NostrKinds.daoStreamWork) {
              workCoordinate = coord;
            }
          }
          break;
        case 'i':
          final ext = ExternalId.tryParse(value);
          if (ext != null && !externalIds.contains(ext)) externalIds.add(ext);
          break;
        case 'rating':
          final parsed = double.tryParse(value);
          if (parsed != null && parsed >= 0) {
            rating = parsed;
            if (tag.length > 2) {
              final scale = double.tryParse(tag[2].trim());
              if (scale != null && scale > 0) ratingScale = scale;
            }
          }
          break;
        case 'l':
          if (tag.length > 2 && tag[2].trim() == 'daostream.review') {
            verdict = _parseVerdict(value);
          }
          break;
        case 'content-warning':
          spoilerWarning ??= value.isEmpty ? 'Contém spoilers' : value;
          break;
      }
    }

    if (dTag.isEmpty || rating == null) return null;
    if (workCoordinate == null && externalIds.isEmpty) return null;

    final clampedRating = rating.clamp(0.0, ratingScale);
    final pubkey = event.pubkey.toLowerCase();

    return ReviewEntity(
      id: id.toLowerCase(),
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamReview,
        pubkey: pubkey,
        identifier: dTag,
      ),
      workCoordinate: workCoordinate,
      externalIds: List.unmodifiable(externalIds),
      authorPubKey: pubkey,
      rating: clampedRating,
      ratingScale: ratingScale,
      verdict: verdict,
      content: event.content ?? '',
      spoilerWarning: spoilerWarning,
      createdAt: createdAt.toUtc(),
    );
  }

  List<List<String>> toTags(ReviewEntity review, {String? relayHint}) {
    final targetKey =
        review.workCoordinate?.toTagValue() ??
        review.externalIds.first.toTagValue();
    final dTag = review.coordinate.identifier.isNotEmpty
        ? review.coordinate.identifier
        : 'review:$targetKey';

    final verdictWire = switch (review.verdict) {
      ReviewVerdict.recommended => 'recommended',
      ReviewVerdict.mixed => 'mixed',
      ReviewVerdict.notRecommended => 'not_recommended',
      null => null,
    };

    return <List<String>>[
      ['d', dTag],
      ['schema', DaoStreamSchemas.reviewV1],
      if (review.workCoordinate != null)
        [
          'a',
          review.workCoordinate!.toTagValue(),
          ?relayHint,
        ],
      for (final ext in review.externalIds) ['i', ext.toTagValue()],
      [
        'rating',
        review.rating.toStringAsFixed(1),
        review.ratingScale.toStringAsFixed(0),
      ],
      if (verdictWire != null) ...[
        ['L', 'daostream.review'],
        ['l', verdictWire, 'daostream.review'],
      ],
      if (review.spoilerWarning != null && review.spoilerWarning!.isNotEmpty)
        ['content-warning', review.spoilerWarning!],
      [
        'alt',
        'Avaliação ${review.rating.toStringAsFixed(1)}/${review.ratingScale.toStringAsFixed(0)} — DaoStream',
      ],
    ];
  }

  ReviewVerdict? _parseVerdict(String raw) {
    switch (raw.toLowerCase()) {
      case 'recommended':
        return ReviewVerdict.recommended;
      case 'mixed':
        return ReviewVerdict.mixed;
      case 'not_recommended':
        return ReviewVerdict.notRecommended;
      default:
        return null;
    }
  }
}

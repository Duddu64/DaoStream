import '../../core/nostr/nostr_parsers.dart';

/// Lista de silenciamento segundo NIP-51 (`kind: 10000`).
class MuteListEntity {
  final String ownerPubKey;
  final Set<String> mutedPubKeys;
  final Set<String> mutedEventIds;
  final Set<String> mutedHashtags;
  final Set<String> mutedWords;
  final DateTime updatedAt;

  const MuteListEntity({
    required this.ownerPubKey,
    this.mutedPubKeys = const {},
    this.mutedEventIds = const {},
    this.mutedHashtags = const {},
    this.mutedWords = const {},
    required this.updatedAt,
  });

  bool isPubKeyMuted(String pubkey) =>
      mutedPubKeys.contains(pubkey.toLowerCase());

  bool isEventMuted(String eventId) =>
      mutedEventIds.contains(eventId.toLowerCase());

  bool matchesContentOrTags(String content, Iterable<String> tags) {
    for (final tag in tags) {
      if (mutedHashtags.contains(tag.toLowerCase())) return true;
    }
    if (mutedWords.isEmpty) return false;
    final lowerContent = content.toLowerCase();
    for (final word in mutedWords) {
      if (word.isNotEmpty && lowerContent.contains(word)) return true;
    }
    return false;
  }
}

/// Solicitação de deleção segundo NIP-09 (`kind: 5`).
class DeletionRequestEntity {
  final String eventId;
  final String authorPubKey;
  final List<String> targetEventIds;
  final List<AddressableCoordinate> targetCoordinates;
  final String reason;
  final DateTime createdAt;

  const DeletionRequestEntity({
    required this.eventId,
    required this.authorPubKey,
    this.targetEventIds = const [],
    this.targetCoordinates = const [],
    this.reason = '',
    required this.createdAt,
  });
}

enum ReportCategory {
  spam('spam'),
  nudity('nudity'),
  profanity('profanity'),
  illegal('illegal'),
  impersonation('impersonation'),
  malware('malware'),
  copyright('copyright'),
  other('other');

  final String wireValue;
  const ReportCategory(this.wireValue);

  static ReportCategory fromWire(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in ReportCategory.values) {
      if (value.wireValue == normalized) return value;
    }
    return other;
  }
}

/// Denúncia segundo NIP-56 (`kind: 1984`).
class ReportEntity {
  final String id;
  final String reporterPubKey;
  final String? targetPubKey;
  final String? targetEventId;
  final AddressableCoordinate? targetCoordinate;
  final ReportCategory category;
  final String details;
  final DateTime createdAt;

  const ReportEntity({
    required this.id,
    required this.reporterPubKey,
    this.targetPubKey,
    this.targetEventId,
    this.targetCoordinate,
    required this.category,
    this.details = '',
    required this.createdAt,
  });
}

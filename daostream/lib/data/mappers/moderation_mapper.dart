import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/moderation.dart';

/// Mappers de moderação e governança NOSTR:
/// - NIP-09 (`kind: 5`) Deleção
/// - NIP-51 (`kind: 10000`) Mute List
/// - NIP-56 (`kind: 1984`) Reports
class ModerationMapper {
  DeletionRequestEntity? tryParseDeletion(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    if (id == null ||
        createdAt == null ||
        event.kind != NostrKinds.eventDeletion ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final eventIds = <String>[];
    final coordinates = <AddressableCoordinate>[];

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2) continue;
      final key = tag[0];
      final value = tag[1].trim();
      if (key == 'e' && isValidHex64(value)) {
        eventIds.add(value.toLowerCase());
      } else if (key == 'a') {
        final coord = AddressableCoordinate.tryParse(value);
        if (coord != null) coordinates.add(coord);
      }
    }

    if (eventIds.isEmpty && coordinates.isEmpty) return null;

    return DeletionRequestEntity(
      eventId: id.toLowerCase(),
      authorPubKey: event.pubkey.toLowerCase(),
      targetEventIds: List.unmodifiable(eventIds),
      targetCoordinates: List.unmodifiable(coordinates),
      reason: event.content ?? '',
      createdAt: createdAt.toUtc(),
    );
  }

  List<List<String>> buildDeletionTags({
    List<String> eventIds = const [],
    List<AddressableCoordinate> coordinates = const [],
    List<int> kinds = const [],
  }) {
    return <List<String>>[
      for (final id in eventIds)
        if (isValidHex64(id)) ['e', id.toLowerCase()],
      for (final coord in coordinates) ['a', coord.toTagValue()],
      for (final kind in kinds.toSet()) ['k', '$kind'],
    ];
  }

  MuteListEntity? tryParseMuteList(NostrEvent event) {
    final createdAt = event.createdAt;
    if (createdAt == null ||
        event.kind != NostrKinds.muteList ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final pubkeys = <String>{};
    final eventIds = <String>{};
    final hashtags = <String>{};
    final words = <String>{};

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2) continue;
      final key = tag[0];
      final value = tag[1].trim().toLowerCase();
      if (value.isEmpty) continue;

      switch (key) {
        case 'p':
          if (isValidHex64(value)) pubkeys.add(value);
          break;
        case 'e':
          if (isValidHex64(value)) eventIds.add(value);
          break;
        case 't':
          hashtags.add(value);
          break;
        case 'word':
          words.add(value);
          break;
      }
    }

    return MuteListEntity(
      ownerPubKey: event.pubkey.toLowerCase(),
      mutedPubKeys: Set.unmodifiable(pubkeys),
      mutedEventIds: Set.unmodifiable(eventIds),
      mutedHashtags: Set.unmodifiable(hashtags),
      mutedWords: Set.unmodifiable(words),
      updatedAt: createdAt.toUtc(),
    );
  }

  List<List<String>> buildMuteListTags(MuteListEntity muteList) {
    return <List<String>>[
      for (final pk in muteList.mutedPubKeys) ['p', pk.toLowerCase()],
      for (final id in muteList.mutedEventIds) ['e', id.toLowerCase()],
      for (final tag in muteList.mutedHashtags) ['t', tag.toLowerCase()],
      for (final word in muteList.mutedWords) ['word', word.toLowerCase()],
    ];
  }

  List<List<String>> buildReportTags({
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
  }) {
    final wire = category.wireValue;
    return <List<String>>[
      if (targetEventId != null && isValidHex64(targetEventId))
        ['e', targetEventId.toLowerCase(), wire],
      if (targetCoordinate != null) ['a', targetCoordinate.toTagValue(), wire],
      if (targetPubKey != null && isValidHex64(targetPubKey))
        ['p', targetPubKey.toLowerCase(), wire],
    ];
  }
}

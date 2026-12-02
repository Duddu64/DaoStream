import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/interaction.dart';

/// Mapper NIP-25 (`kind: 7` Reactions) e NIP-18 (`kind: 6`/`16` Reposts).
class InteractionMapper {
  InteractionEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    final kind = event.kind;
    if (id == null ||
        createdAt == null ||
        kind == null ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    InteractionType? type;
    if (kind == NostrKinds.reaction) {
      // NIP-25: '-' representa downvote/dislike; demais valores ('+', emoji) contam como reação positiva.
      if ((event.content ?? '').trim() == '-') return null;
      type = InteractionType.like;
    } else if (kind == NostrKinds.repost || kind == NostrKinds.genericRepost) {
      type = InteractionType.repost;
    } else {
      return null;
    }

    String? targetEventId;
    AddressableCoordinate? targetCoord;
    int? targetKind;

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2) continue;
      final key = tag[0];
      final value = tag[1].trim();
      if (key == 'e' && isValidHex64(value)) {
        // NIP-25: o último `e` tag aponta para o evento reagido.
        targetEventId = value.toLowerCase();
      } else if (key == 'a') {
        final parsed = AddressableCoordinate.tryParse(value);
        if (parsed != null) targetCoord = parsed;
      } else if (key == 'k') {
        targetKind = int.tryParse(value);
      }
    }

    if (targetEventId == null && targetCoord == null) return null;

    return InteractionEntity(
      eventId: id.toLowerCase(),
      targetEventId: targetEventId,
      targetCoordinate: targetCoord,
      targetKind: targetKind,
      senderPubKey: event.pubkey.toLowerCase(),
      type: type,
      content: (event.content ?? '+').trim().isEmpty
          ? '+'
          : (event.content ?? '+').trim(),
      createdAt: createdAt.toUtc(),
    );
  }

  List<List<String>> buildReactionTags({
    String? targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int? targetKind,
    String? relayHint,
  }) {
    return <List<String>>[
      if (targetEventId != null && isValidHex64(targetEventId))
        ['e', targetEventId.toLowerCase(), ?relayHint],
      if (targetCoordinate != null)
        ['a', targetCoordinate.toTagValue(), ?relayHint],
      ['p', targetPubKey.toLowerCase(), ?relayHint],
      if (targetKind != null) ['k', '$targetKind'],
    ];
  }

  List<List<String>> buildRepostTags({
    required String targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int targetKind = NostrKinds.shortTextNote,
    String? relayHint,
  }) {
    return <List<String>>[
      ['e', targetEventId.toLowerCase(), relayHint ?? ''],
      if (targetCoordinate != null)
        ['a', targetCoordinate.toTagValue(), relayHint ?? ''],
      ['p', targetPubKey.toLowerCase()],
      if (targetKind != NostrKinds.shortTextNote) ['k', '$targetKind'],
    ];
  }
}

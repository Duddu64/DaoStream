import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/follow_list.dart';

/// Mapper NIP-02 (`kind: 3`) para listas de contatos seguidos.
class FollowListMapper {
  FollowListEntity? tryFromNostrEvent(NostrEvent event) {
    final createdAt = event.createdAt;
    if (createdAt == null ||
        event.kind != NostrKinds.followList ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final seen = <String>{};
    final contacts = <FollowContact>[];

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2 || tag[0] != 'p') continue;
      final pk = tag[1].trim().toLowerCase();
      if (!isValidHex64(pk) || !seen.add(pk)) continue;

      final relayHint = tag.length >= 3 && tag[2].trim().startsWith('wss://')
          ? tag[2].trim()
          : null;
      final petname = tag.length >= 4 && tag[3].trim().isNotEmpty
          ? tag[3].trim()
          : null;

      contacts.add(
        FollowContact(pubKey: pk, relayHint: relayHint, petname: petname),
      );
    }

    return FollowListEntity(
      ownerPubKey: event.pubkey.toLowerCase(),
      contacts: List.unmodifiable(contacts),
      updatedAt: createdAt.toUtc(),
    );
  }

  List<List<String>> toTags(FollowListEntity list) {
    return list.contacts
        .where((c) => isValidHex64(c.pubKey))
        .map(
          (c) => <String>[
            'p',
            c.pubKey.toLowerCase(),
            if (c.relayHint != null || c.petname != null) c.relayHint ?? '',
            if (c.petname != null) c.petname!,
          ],
        )
        .toList(growable: false);
  }
}

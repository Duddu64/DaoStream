import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/tag.dart';

class PostMapper {
  /// Tenta converter um [NostrEvent] em [PostEntity].
  /// Retorna `null` para eventos estruturalmente incompletos, evitando derrubar streams.
  PostEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final content = event.content;
    final createdAt = event.createdAt;
    if (id == null ||
        content == null ||
        createdAt == null ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final tags = event.tags ?? const <List<String>>[];
    final replyRefs = Nip10ReplyRefs.parse(tags);

    AddressableCoordinate? workCoordinate;
    String? spoilerWarning;
    final seenTags = <String>{};
    final extractedTags = <TagEntity>[];

    for (final tagList in tags) {
      if (tagList.isEmpty) continue;

      final key = tagList[0];
      final value = tagList.length > 1 ? tagList[1].trim() : '';

      if (key == 't' && value.isNotEmpty) {
        final normalized = value.toLowerCase();
        if (seenTags.add(normalized)) {
          extractedTags.add(TagEntity(id: normalized, name: normalized));
        }
      } else if (key == 'a' && workCoordinate == null && value.isNotEmpty) {
        final coord = AddressableCoordinate.tryParse(value);
        if (coord != null && coord.kind == NostrKinds.daoStreamWork) {
          workCoordinate = coord;
        }
      } else if (key == 'content-warning' && spoilerWarning == null) {
        // NIP-36: motivo vazio ainda indica conteúdo sensível/spoiler.
        spoilerWarning = value.isEmpty ? 'Conteúdo sensível / Spoiler' : value;
      }
    }

    return PostEntity(
      id: id.toLowerCase(),
      authorPubKey: event.pubkey.toLowerCase(),
      content: content,
      createdAt: createdAt.toUtc(),
      rootEventId: replyRefs.rootEventId,
      replyToEventId: replyRefs.replyToEventId,
      referencedWorkCoordinate: workCoordinate,
      spoilerWarning: spoilerWarning,
      tags: List.unmodifiable(extractedTags),
    );
  }

  PostEntity fromNostrEvent(NostrEvent event) {
    final mapped = tryFromNostrEvent(event);
    if (mapped == null) {
      throw const FormatException('NostrEvent inválido para PostEntity.');
    }
    return mapped;
  }
}

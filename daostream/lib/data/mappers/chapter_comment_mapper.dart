import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/chapter_comment.dart';

/// Mapper NIP-22 (`kind: 1111`) + NIP-36 (`content-warning`) para discussões
/// em obras (`35001`) e capítulos (`35002`).
class ChapterCommentMapper {
  ChapterCommentEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    final content = event.content;
    if (id == null ||
        createdAt == null ||
        content == null ||
        event.kind != NostrKinds.comment ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    AddressableCoordinate? rootAddress;
    int? rootKind;
    String? parentEventId;
    String? spoilerWarning;

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final value = tag.length > 1 ? tag[1].trim() : '';

      switch (key) {
        case 'A':
          rootAddress ??= AddressableCoordinate.tryParse(value);
          break;
        case 'K':
          rootKind ??= int.tryParse(value);
          break;
        case 'e':
          if (parentEventId == null && isValidHex64(value)) {
            parentEventId = value.toLowerCase();
          }
          break;
        case 'content-warning':
          spoilerWarning ??= value.isEmpty ? 'Contém spoilers' : value;
          break;
      }
    }

    if (rootAddress == null) return null;

    return ChapterCommentEntity(
      id: id.toLowerCase(),
      authorPubKey: event.pubkey.toLowerCase(),
      rootAddress: rootAddress,
      rootKind: rootKind ?? rootAddress.kind,
      parentEventId: parentEventId,
      content: content,
      spoilerWarning: spoilerWarning,
      createdAt: createdAt.toUtc(),
    );
  }

  /// Gera tags NIP-22 canônicas (`A`/`K`/`P` para raiz e `a`/`k`/`p`/`e` para pai).
  List<List<String>> toTags({
    required AddressableCoordinate rootAddress,
    String? parentEventId,
    String? parentAuthorPubKey,
    String? relayHint,
    String? spoilerWarning,
  }) {
    final hint = relayHint ?? '';
    final isReplyToComment =
        parentEventId != null && isValidHex64(parentEventId);

    return <List<String>>[
      ['A', rootAddress.toTagValue(), hint],
      ['K', '${rootAddress.kind}'],
      ['P', rootAddress.pubkey, hint],
      if (isReplyToComment) ...[
        ['e', parentEventId.toLowerCase(), hint],
        ['k', '${NostrKinds.comment}'],
        if (parentAuthorPubKey != null && isValidHex64(parentAuthorPubKey))
          ['p', parentAuthorPubKey.toLowerCase(), hint],
      ] else ...[
        ['a', rootAddress.toTagValue(), hint],
        ['k', '${rootAddress.kind}'],
        ['p', rootAddress.pubkey, hint],
      ],
      if (spoilerWarning != null && spoilerWarning.trim().isNotEmpty)
        ['content-warning', spoilerWarning.trim()],
    ];
  }
}

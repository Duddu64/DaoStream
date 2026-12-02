import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/relay_status.dart';

/// Mapper NIP-65 (`kind: 10002`) para listas de relays de leitura/escrita.
class RelayListMapper {
  RelayListEntity? tryFromNostrEvent(NostrEvent event) {
    final createdAt = event.createdAt;
    if (createdAt == null ||
        event.kind != NostrKinds.relayList ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final seenUrls = <String>{};
    final relays = <RelayEntity>[];

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2 || tag[0] != 'r') continue;
      final rawUrl = _sanitizeRelayUrl(tag[1]);
      if (rawUrl == null || !seenUrls.add(rawUrl)) continue;

      final marker = tag.length >= 3 ? tag[2].trim().toLowerCase() : '';
      final isRead = marker.isEmpty || marker == 'read';
      final isWrite = marker.isEmpty || marker == 'write';

      relays.add(
        RelayEntity(
          url: rawUrl,
          isReadEnabled: isRead,
          isWriteEnabled: isWrite,
        ),
      );
    }

    return RelayListEntity(
      ownerPubKey: event.pubkey.toLowerCase(),
      relays: List.unmodifiable(relays),
      updatedAt: createdAt.toUtc(),
    );
  }

  List<List<String>> toTags(List<RelayEntity> relays) {
    final tags = <List<String>>[];
    for (final relay in relays) {
      final safeUrl = _sanitizeRelayUrl(relay.url);
      if (safeUrl == null) continue;
      if (relay.isReadEnabled && relay.isWriteEnabled) {
        tags.add(['r', safeUrl]);
      } else if (relay.isReadEnabled) {
        tags.add(['r', safeUrl, 'read']);
      } else if (relay.isWriteEnabled) {
        tags.add(['r', safeUrl, 'write']);
      }
    }
    return tags;
  }

  static String? _sanitizeRelayUrl(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'wss' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    final normalized = uri.toString().replaceFirst(RegExp(r'/$'), '');
    return normalized;
  }
}

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';

/// Mapper BUD-03 (`kind: 10063`) para a lista pessoal de servidores Blossom do usuário.
class BlossomServerListMapper {
  List<String>? tryFromNostrEvent(NostrEvent event) {
    if (event.kind != NostrKinds.blossomServerList ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final servers = <String>[];
    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2 || tag[0] != 'server') continue;
      final safe = NostrUrlValidator.sanitizeHttpsUrl(tag[1]);
      if (safe == null) continue;
      final normalized = safe.replaceFirst(RegExp(r'/$'), '');
      if (!servers.contains(normalized)) {
        servers.add(normalized);
      }
    }
    return List.unmodifiable(servers);
  }

  List<List<String>> toTags(List<String> serverUrls) {
    final seen = <String>{};
    final tags = <List<String>>[];
    for (final raw in serverUrls) {
      final safe = NostrUrlValidator.sanitizeHttpsUrl(raw);
      if (safe == null) continue;
      final normalized = safe.replaceFirst(RegExp(r'/$'), '');
      if (seen.add(normalized)) {
        tags.add(['server', normalized]);
      }
    }
    return tags;
  }
}

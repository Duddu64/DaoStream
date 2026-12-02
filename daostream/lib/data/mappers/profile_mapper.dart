import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/user_profile.dart';

/// Mapper NIP-01 + NIP-24 para metadados de perfil (`kind: 0`).
class ProfileMapper {
  UserProfileEntity? tryFromNostrEvent(NostrEvent event) {
    if (event.kind != NostrKinds.metadata ||
        event.content == null ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(event.content!);
      if (raw is! Map<String, dynamic>) return null;
      decoded = raw;
    } catch (_) {
      return null;
    }

    String? readString(String key) {
      final value = decoded[key];
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final name = readString('name') ?? '';
    final displayName = readString('display_name') ?? readString('displayName');
    final about = readString('about');
    final picture = NostrUrlValidator.sanitizeHttpsUrl(readString('picture'));
    final banner = NostrUrlValidator.sanitizeHttpsUrl(readString('banner'));
    final website = NostrUrlValidator.sanitizeHttpsUrl(readString('website'));
    final nip05 = readString('nip05')?.toLowerCase();
    final lud16 = readString('lud16')?.toLowerCase();

    return UserProfileEntity(
      pubKey: event.pubkey.toLowerCase(),
      name: name,
      displayName: displayName,
      about: about,
      pictureUrl: picture,
      bannerUrl: banner,
      nip05: nip05,
      lud16: lud16,
      website: website,
      updatedAt: event.createdAt?.toUtc(),
    );
  }
}

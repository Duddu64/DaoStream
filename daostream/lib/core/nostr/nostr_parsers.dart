import 'package:dart_nostr/dart_nostr.dart';

final RegExp _hex64Regex = RegExp(r'^[0-9a-fA-F]{64}$');
final RegExp _hex128Regex = RegExp(r'^[0-9a-fA-F]{128}$');

bool isValidHex64(String? value) =>
    value != null && _hex64Regex.hasMatch(value);

bool isValidHex128(String? value) =>
    value != null && _hex128Regex.hasMatch(value);

/// Coordenada canônica de evento addressable NOSTR (`<kind>:<pubkey>:<d>`).
///
/// Preserva integralmente `pubkey` (evitando colisão de slugs entre autores)
/// e suporta identificadores `d` que contenham `:`.
class AddressableCoordinate {
  final int kind;
  final String pubkey;
  final String identifier;

  const AddressableCoordinate({
    required this.kind,
    required this.pubkey,
    required this.identifier,
  });

  String toTagValue() => '$kind:$pubkey:$identifier';

  static AddressableCoordinate? tryParse(String raw) {
    final firstColon = raw.indexOf(':');
    if (firstColon <= 0) return null;

    final secondColon = raw.indexOf(':', firstColon + 1);
    if (secondColon <= firstColon + 1) return null;

    final kind = int.tryParse(raw.substring(0, firstColon));
    final pubkey = raw.substring(firstColon + 1, secondColon).toLowerCase();
    final identifier = raw.substring(secondColon + 1);

    if (kind == null || kind < 30000 || kind >= 40000) return null;
    if (!isValidHex64(pubkey)) return null;
    if (identifier.isEmpty) return null;

    return AddressableCoordinate(
      kind: kind,
      pubkey: pubkey,
      identifier: identifier,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AddressableCoordinate &&
          kind == other.kind &&
          pubkey == other.pubkey &&
          identifier == other.identifier;

  @override
  int get hashCode => Object.hash(kind, pubkey, identifier);

  @override
  String toString() => toTagValue();
}

/// Referências de thread extraídas segundo NIP-10.
class Nip10ReplyRefs {
  final String? rootEventId;
  final String? replyToEventId;
  final List<String> mentionEventIds;

  const Nip10ReplyRefs({
    this.rootEventId,
    this.replyToEventId,
    this.mentionEventIds = const [],
  });

  static Nip10ReplyRefs parse(List<List<String>> tags) {
    String? markedRoot;
    String? markedReply;
    final mentions = <String>[];
    final positional = <String>[];

    for (final tag in tags) {
      if (tag.length < 2 || tag[0] != 'e') continue;
      final eventId = tag[1].toLowerCase();
      if (!isValidHex64(eventId)) continue;

      final marker = tag.length >= 4 ? tag[3].trim().toLowerCase() : '';
      switch (marker) {
        case 'root':
          markedRoot ??= eventId;
          break;
        case 'reply':
          markedReply ??= eventId;
          break;
        case 'mention':
          mentions.add(eventId);
          break;
        default:
          positional.add(eventId);
          break;
      }
    }

    // NIP-10: se houver marcadores explícitos, ignorar convenção posicional legada.
    if (markedRoot != null || markedReply != null || mentions.isNotEmpty) {
      return Nip10ReplyRefs(
        rootEventId: markedRoot ?? markedReply,
        replyToEventId: markedReply ?? markedRoot,
        mentionEventIds: List.unmodifiable(mentions),
      );
    }

    if (positional.isEmpty) {
      return const Nip10ReplyRefs();
    }

    if (positional.length == 1) {
      return Nip10ReplyRefs(
        rootEventId: positional.first,
        replyToEventId: positional.first,
      );
    }

    return Nip10ReplyRefs(
      rootEventId: positional.first,
      replyToEventId: positional.last,
      mentionEventIds: List.unmodifiable(
        positional.sublist(1, positional.length - 1),
      ),
    );
  }
}

/// Validação e sanitização defensiva de URLs externas vindas de eventos NOSTR.
abstract final class NostrUrlValidator {
  static String? sanitizeHttpsUrl(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > 2048) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.scheme.toLowerCase() != 'https') {
      return null;
    }
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if (_isPrivateOrLocalHost(uri.host)) return null;

    return uri.toString();
  }

  static bool isSafeHttpsUrl(String? raw) => sanitizeHttpsUrl(raw) != null;

  static bool _isPrivateOrLocalHost(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost' ||
        lower == '::1' ||
        lower == '[::1]' ||
        lower.endsWith('.local') ||
        lower.endsWith('.internal')) {
      return true;
    }

    final ipv4Parts = lower.split('.');
    if (ipv4Parts.length == 4 &&
        ipv4Parts.every((p) => int.tryParse(p) != null)) {
      final a = int.parse(ipv4Parts[0]);
      final b = int.parse(ipv4Parts[1]);
      if (a == 10 || a == 127 || a == 0) return true;
      if (a == 169 && b == 254) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
    }

    return false;
  }
}

/// Helpers NIP-19 (Bech32) com fallback seguro para exibição na UI.
abstract final class Nip19Helper {
  static String? tryEncodeNpub(String hexPubKey, {Nostr? nostr}) {
    if (!isValidHex64(hexPubKey)) return null;
    try {
      final instance = nostr ?? Nostr.instance;
      return instance.services.bech32.encodePublicKeyToNpub(
        hexPubKey.toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  static String? tryEncodeNsec(String hexPrivateKey, {Nostr? nostr}) {
    if (!isValidHex64(hexPrivateKey)) return null;
    try {
      final instance = nostr ?? Nostr.instance;
      return instance.services.bech32.encodePrivateKeyToNsec(
        hexPrivateKey.toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  static String? tryDecodeNpub(String npub, {Nostr? nostr}) {
    final trimmed = npub.trim();
    if (!trimmed.startsWith('npub1')) return null;
    try {
      final instance = nostr ?? Nostr.instance;
      final decoded = instance.services.bech32.decodeNpubKeyToPublicKey(
        trimmed,
      );
      return isValidHex64(decoded) ? decoded.toLowerCase() : null;
    } catch (_) {
      return null;
    }
  }

  static String? tryDecodeNsec(String nsec, {Nostr? nostr}) {
    final trimmed = nsec.trim();
    if (!trimmed.startsWith('nsec1')) return null;
    try {
      final instance = nostr ?? Nostr.instance;
      final decoded = instance.services.bech32.decodeNsecKeyToPrivateKey(
        trimmed,
      );
      return isValidHex64(decoded) ? decoded.toLowerCase() : null;
    } catch (_) {
      return null;
    }
  }

  static String formatShortPubKey(String hexPubKey, {Nostr? nostr}) {
    final npub = tryEncodeNpub(hexPubKey, nostr: nostr);
    final value = npub ?? hexPubKey;
    if (value.length <= 16) return value;
    return '${value.substring(0, 10)}...${value.substring(value.length - 6)}';
  }
}

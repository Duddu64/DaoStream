import 'dart:convert';
import 'dart:typed_data';

import '../nostr/nostr_kinds.dart';
import '../nostr/nostr_parsers.dart';

/// Destino tipado de um Deep Link suportado pelo DaoStream
/// (`daostream://...`, `nostr:...` ou entidade NIP-19 colada diretamente).
enum DaoStreamDeepLinkType { work, profile, post, clip }

/// Resultado parseado de um link interno ou entidade NOSTR NIP-19.
class DaoStreamDeepLink {
  final DaoStreamDeepLinkType type;
  final String rawInput;
  final AddressableCoordinate? workCoordinate;
  final String? pubKeyHex;
  final String? eventIdHex;
  final List<String> relayHints;

  const DaoStreamDeepLink._({
    required this.type,
    required this.rawInput,
    this.workCoordinate,
    this.pubKeyHex,
    this.eventIdHex,
    this.relayHints = const <String>[],
  });

  DaoStreamDeepLink.work({
    required String rawInput,
    required AddressableCoordinate coordinate,
    List<String> relayHints = const <String>[],
  }) : this._(
         type: DaoStreamDeepLinkType.work,
         rawInput: rawInput,
         workCoordinate: coordinate,
         pubKeyHex: coordinate.pubkey,
         relayHints: relayHints,
       );

  const DaoStreamDeepLink.profile({
    required String rawInput,
    required String pubKeyHex,
    List<String> relayHints = const <String>[],
  }) : this._(
         type: DaoStreamDeepLinkType.profile,
         rawInput: rawInput,
         pubKeyHex: pubKeyHex,
         relayHints: relayHints,
       );

  const DaoStreamDeepLink.post({
    required String rawInput,
    required String eventIdHex,
    String? authorPubKeyHex,
    List<String> relayHints = const <String>[],
  }) : this._(
         type: DaoStreamDeepLinkType.post,
         rawInput: rawInput,
         eventIdHex: eventIdHex,
         pubKeyHex: authorPubKeyHex,
         relayHints: relayHints,
       );

  const DaoStreamDeepLink.clip({
    required String rawInput,
    required String eventIdHex,
    String? authorPubKeyHex,
    List<String> relayHints = const <String>[],
  }) : this._(
         type: DaoStreamDeepLinkType.clip,
         rawInput: rawInput,
         eventIdHex: eventIdHex,
         pubKeyHex: authorPubKeyHex,
         relayHints: relayHints,
       );

  // ---------------------------------------------------------------------------
  // Builders canônicos de compartilhamento & QR Code
  // ---------------------------------------------------------------------------

  static String buildProfileUri(String pubKeyHex) {
    final norm = pubKeyHex.trim().toLowerCase();
    final npub = Nip19Codec.encodeNpub(norm) ?? norm;
    return 'daostream://profile/$npub';
  }

  static String buildProfileNostrUri(String pubKeyHex) {
    final norm = pubKeyHex.trim().toLowerCase();
    final npub = Nip19Codec.encodeNpub(norm) ?? norm;
    return 'nostr:$npub';
  }

  static String buildWorkUri(AddressableCoordinate coordinate) {
    final naddr = Nip19Codec.encodeNaddr(coordinate);
    if (naddr != null) {
      return 'daostream://work/$naddr';
    }
    return 'daostream://work/${Uri.encodeComponent(coordinate.toTagValue())}';
  }

  static String buildWorkNostrUri(AddressableCoordinate coordinate) {
    final naddr = Nip19Codec.encodeNaddr(coordinate);
    if (naddr != null) {
      return 'nostr:$naddr';
    }
    return 'nostr:${coordinate.toTagValue()}';
  }

  static String buildPostUri(String eventIdHex) {
    final norm = eventIdHex.trim().toLowerCase();
    final note = Nip19Codec.encodeNote(norm) ?? norm;
    return 'daostream://post/$note';
  }

  static String buildPostNostrUri(String eventIdHex) {
    final norm = eventIdHex.trim().toLowerCase();
    final note = Nip19Codec.encodeNote(norm) ?? norm;
    return 'nostr:$note';
  }

  static String buildClipUri(String eventIdHex) {
    final norm = eventIdHex.trim().toLowerCase();
    final note = Nip19Codec.encodeNote(norm) ?? norm;
    return 'daostream://clip/$note';
  }

  // ---------------------------------------------------------------------------
  // Parser unificado (`daostream://`, `nostr:` e NIP-19 direto)
  // ---------------------------------------------------------------------------

  static DaoStreamDeepLink? tryParse(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > 2048) return null;

    final lower = trimmed.toLowerCase();
    if (lower.startsWith('daostream://')) {
      return _parseDaoStreamScheme(trimmed);
    }

    if (lower.startsWith('nostr:')) {
      final payload = trimmed.substring('nostr:'.length).trim();
      return _parseNostrPayload(payload, rawInput: trimmed);
    }

    // Também aceita entidades coladas diretamente (npub1, note1, naddr1, nevent1, nprofile1, 35001:...)
    return _parseNostrPayload(trimmed, rawInput: trimmed);
  }

  static DaoStreamDeepLink? _parseDaoStreamScheme(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme.toLowerCase() != 'daostream') return null;

    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments
        .map((s) => Uri.decodeComponent(s).trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    switch (host) {
      case 'profile':
      case 'user':
      case 'u':
        final target = segments.isNotEmpty
            ? segments.first
            : (uri.queryParameters['pubkey'] ??
                  uri.queryParameters['npub'] ??
                  '');
        return _resolveProfileTarget(target, rawInput: raw);

      case 'work':
      case 'w':
      case 'manga':
        if (segments.length >= 2 && isValidHex64(segments[0])) {
          final coord = AddressableCoordinate(
            kind: NostrKinds.daoStreamWork,
            pubkey: segments[0].toLowerCase(),
            identifier: segments.sublist(1).join('/'),
          );
          return DaoStreamDeepLink.work(rawInput: raw, coordinate: coord);
        }
        final target = segments.isNotEmpty
            ? segments.join('/')
            : (uri.queryParameters['a'] ?? uri.queryParameters['naddr'] ?? '');
        return _resolveWorkTarget(target, rawInput: raw);

      case 'post':
      case 'note':
      case 'p':
        final target = segments.isNotEmpty
            ? segments.first
            : (uri.queryParameters['id'] ?? uri.queryParameters['note'] ?? '');
        return _resolvePostTarget(target, rawInput: raw, isClip: false);

      case 'clip':
      case 'video':
      case 'reel':
      case 'reels':
        final target = segments.isNotEmpty
            ? segments.first
            : (uri.queryParameters['id'] ?? uri.queryParameters['note'] ?? '');
        return _resolvePostTarget(target, rawInput: raw, isClip: true);

      default:
        // Permite `daostream://<npub1|naddr1|note1|nevent1|nprofile1>`
        if (host.isNotEmpty) {
          final combined = segments.isEmpty ? host : '$host/${segments.join('/')}';
          return _parseNostrPayload(combined, rawInput: raw);
        }
        return null;
    }
  }

  static DaoStreamDeepLink? _parseNostrPayload(
    String payload, {
    required String rawInput,
  }) {
    final clean = payload.trim();
    if (clean.isEmpty) return null;

    // Coordenada direta `35001:<pubkey>:<d>`
    final directCoord = AddressableCoordinate.tryParse(clean);
    if (directCoord != null && directCoord.kind == NostrKinds.daoStreamWork) {
      return DaoStreamDeepLink.work(rawInput: rawInput, coordinate: directCoord);
    }

    // Event ID hex direto vindo de `nostr:<hex64>`
    if (rawInput.toLowerCase().startsWith('nostr:') && isValidHex64(clean)) {
      return DaoStreamDeepLink.post(
        rawInput: rawInput,
        eventIdHex: clean.toLowerCase(),
      );
    }

    final decoded = Nip19Codec.tryDecode(clean);
    if (decoded == null) return null;

    switch (decoded.prefix) {
      case 'npub':
      case 'nprofile':
        if (decoded.pubKeyHex == null) return null;
        return DaoStreamDeepLink.profile(
          rawInput: rawInput,
          pubKeyHex: decoded.pubKeyHex!,
          relayHints: decoded.relays,
        );

      case 'note':
      case 'nevent':
        if (decoded.eventIdHex == null) return null;
        final isVideoKind =
            decoded.kind == NostrKinds.video ||
            decoded.kind == NostrKinds.shortVideo;
        if (isVideoKind) {
          return DaoStreamDeepLink.clip(
            rawInput: rawInput,
            eventIdHex: decoded.eventIdHex!,
            authorPubKeyHex: decoded.pubKeyHex,
            relayHints: decoded.relays,
          );
        }
        return DaoStreamDeepLink.post(
          rawInput: rawInput,
          eventIdHex: decoded.eventIdHex!,
          authorPubKeyHex: decoded.pubKeyHex,
          relayHints: decoded.relays,
        );

      case 'naddr':
        final coord = decoded.coordinate;
        if (coord == null || coord.kind != NostrKinds.daoStreamWork) {
          return null;
        }
        return DaoStreamDeepLink.work(
          rawInput: rawInput,
          coordinate: coord,
          relayHints: decoded.relays,
        );

      default:
        return null;
    }
  }

  static DaoStreamDeepLink? _resolveProfileTarget(
    String target, {
    required String rawInput,
  }) {
    final clean = target.trim();
    if (clean.isEmpty) return null;
    if (isValidHex64(clean)) {
      return DaoStreamDeepLink.profile(
        rawInput: rawInput,
        pubKeyHex: clean.toLowerCase(),
      );
    }
    final decoded = Nip19Codec.tryDecode(clean);
    if (decoded != null &&
        (decoded.prefix == 'npub' || decoded.prefix == 'nprofile') &&
        decoded.pubKeyHex != null) {
      return DaoStreamDeepLink.profile(
        rawInput: rawInput,
        pubKeyHex: decoded.pubKeyHex!,
        relayHints: decoded.relays,
      );
    }
    return null;
  }

  static DaoStreamDeepLink? _resolveWorkTarget(
    String target, {
    required String rawInput,
  }) {
    final clean = target.trim();
    if (clean.isEmpty) return null;
    final directCoord = AddressableCoordinate.tryParse(clean);
    if (directCoord != null && directCoord.kind == NostrKinds.daoStreamWork) {
      return DaoStreamDeepLink.work(rawInput: rawInput, coordinate: directCoord);
    }
    final decoded = Nip19Codec.tryDecode(clean);
    if (decoded != null &&
        decoded.prefix == 'naddr' &&
        decoded.coordinate != null &&
        decoded.coordinate!.kind == NostrKinds.daoStreamWork) {
      return DaoStreamDeepLink.work(
        rawInput: rawInput,
        coordinate: decoded.coordinate!,
        relayHints: decoded.relays,
      );
    }
    return null;
  }

  static DaoStreamDeepLink? _resolvePostTarget(
    String target, {
    required String rawInput,
    required bool isClip,
  }) {
    final clean = target.trim();
    if (clean.isEmpty) return null;
    if (isValidHex64(clean)) {
      return isClip
          ? DaoStreamDeepLink.clip(
              rawInput: rawInput,
              eventIdHex: clean.toLowerCase(),
            )
          : DaoStreamDeepLink.post(
              rawInput: rawInput,
              eventIdHex: clean.toLowerCase(),
            );
    }
    final decoded = Nip19Codec.tryDecode(clean);
    if (decoded != null &&
        (decoded.prefix == 'note' || decoded.prefix == 'nevent') &&
        decoded.eventIdHex != null) {
      final clip =
          isClip ||
          decoded.kind == NostrKinds.video ||
          decoded.kind == NostrKinds.shortVideo;
      return clip
          ? DaoStreamDeepLink.clip(
              rawInput: rawInput,
              eventIdHex: decoded.eventIdHex!,
              authorPubKeyHex: decoded.pubKeyHex,
              relayHints: decoded.relays,
            )
          : DaoStreamDeepLink.post(
              rawInput: rawInput,
              eventIdHex: decoded.eventIdHex!,
              authorPubKeyHex: decoded.pubKeyHex,
              relayHints: decoded.relays,
            );
    }
    return null;
  }
}

/// Entidade NIP-19 decodificada (Bech32 + TLV).
class DecodedNip19 {
  final String prefix;
  final String? pubKeyHex;
  final String? eventIdHex;
  final AddressableCoordinate? coordinate;
  final int? kind;
  final List<String> relays;

  const DecodedNip19({
    required this.prefix,
    this.pubKeyHex,
    this.eventIdHex,
    this.coordinate,
    this.kind,
    this.relays = const <String>[],
  });
}

/// Codec NIP-19 (Bech32 + TLV) em Dart puro para `npub`, `note`, `nprofile`,
/// `nevent` e `naddr` sem depender de código nativo.
abstract final class Nip19Codec {
  static const String _charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';
  static const List<int> _generator = <int>[
    0x3b6a57b2,
    0x26508e6d,
    0x1ea119fa,
    0x3d4233dd,
    0x2a1462b3,
  ];

  static String? encodeNpub(String hexPubKey) {
    final bytes = _hexToBytes(hexPubKey);
    if (bytes == null || bytes.length != 32) return null;
    return _bech32Encode('npub', bytes);
  }

  static String? encodeNote(String hexEventId) {
    final bytes = _hexToBytes(hexEventId);
    if (bytes == null || bytes.length != 32) return null;
    return _bech32Encode('note', bytes);
  }

  static String? encodeNaddr(
    AddressableCoordinate coordinate, {
    List<String> relays = const <String>[],
  }) {
    final authorBytes = _hexToBytes(coordinate.pubkey);
    if (authorBytes == null || authorBytes.length != 32) return null;
    final dBytes = utf8.encode(coordinate.identifier);
    if (dBytes.length > 255) return null;

    final builder = BytesBuilder(copy: false);
    // Type 0: identifier (d)
    builder.addByte(0);
    builder.addByte(dBytes.length);
    builder.add(dBytes);

    // Type 1: relay hints
    for (final relay in relays) {
      final rBytes = utf8.encode(relay.trim());
      if (rBytes.isNotEmpty && rBytes.length <= 255) {
        builder.addByte(1);
        builder.addByte(rBytes.length);
        builder.add(rBytes);
      }
    }

    // Type 2: author pubkey (32 bytes)
    builder.addByte(2);
    builder.addByte(32);
    builder.add(authorBytes);

    // Type 3: kind (uint32 big-endian)
    final kindBytes = ByteData(4)..setUint32(0, coordinate.kind, Endian.big);
    builder.addByte(3);
    builder.addByte(4);
    builder.add(kindBytes.buffer.asUint8List());

    return _bech32Encode('naddr', builder.toBytes());
  }

  static String? encodeNevent({
    required String eventIdHex,
    String? authorPubKeyHex,
    int? kind,
    List<String> relays = const <String>[],
  }) {
    final idBytes = _hexToBytes(eventIdHex);
    if (idBytes == null || idBytes.length != 32) return null;

    final builder = BytesBuilder(copy: false);
    // Type 0: event id
    builder.addByte(0);
    builder.addByte(32);
    builder.add(idBytes);

    for (final relay in relays) {
      final rBytes = utf8.encode(relay.trim());
      if (rBytes.isNotEmpty && rBytes.length <= 255) {
        builder.addByte(1);
        builder.addByte(rBytes.length);
        builder.add(rBytes);
      }
    }

    if (authorPubKeyHex != null) {
      final authorBytes = _hexToBytes(authorPubKeyHex);
      if (authorBytes != null && authorBytes.length == 32) {
        builder.addByte(2);
        builder.addByte(32);
        builder.add(authorBytes);
      }
    }

    if (kind != null && kind >= 0) {
      final kindBytes = ByteData(4)..setUint32(0, kind, Endian.big);
      builder.addByte(3);
      builder.addByte(4);
      builder.add(kindBytes.buffer.asUint8List());
    }

    return _bech32Encode('nevent', builder.toBytes());
  }

  static DecodedNip19? tryDecode(String input) {
    final decoded = _bech32Decode(input);
    if (decoded == null) return null;

    final hrp = decoded.hrp;
    final bytes = decoded.bytes;

    switch (hrp) {
      case 'npub':
        if (bytes.length != 32) return null;
        return DecodedNip19(prefix: 'npub', pubKeyHex: _bytesToHex(bytes));

      case 'note':
        if (bytes.length != 32) return null;
        return DecodedNip19(prefix: 'note', eventIdHex: _bytesToHex(bytes));

      case 'nprofile':
        final tlvs = _parseTlv(bytes);
        if (tlvs == null) return null;
        String? pubkey;
        final relays = <String>[];
        for (final entry in tlvs) {
          if (entry.type == 0 && entry.value.length == 32) {
            pubkey ??= _bytesToHex(entry.value);
          } else if (entry.type == 1) {
            final r = utf8.decode(entry.value, allowMalformed: true).trim();
            if (r.isNotEmpty) relays.add(r);
          }
        }
        if (pubkey == null) return null;
        return DecodedNip19(
          prefix: 'nprofile',
          pubKeyHex: pubkey,
          relays: List<String>.unmodifiable(relays),
        );

      case 'nevent':
        final tlvs = _parseTlv(bytes);
        if (tlvs == null) return null;
        String? eventId;
        String? author;
        int? kind;
        final relays = <String>[];
        for (final entry in tlvs) {
          if (entry.type == 0 && entry.value.length == 32) {
            eventId ??= _bytesToHex(entry.value);
          } else if (entry.type == 1) {
            final r = utf8.decode(entry.value, allowMalformed: true).trim();
            if (r.isNotEmpty) relays.add(r);
          } else if (entry.type == 2 && entry.value.length == 32) {
            author ??= _bytesToHex(entry.value);
          } else if (entry.type == 3 && entry.value.length == 4) {
            kind ??= ByteData.sublistView(entry.value).getUint32(0, Endian.big);
          }
        }
        if (eventId == null) return null;
        return DecodedNip19(
          prefix: 'nevent',
          eventIdHex: eventId,
          pubKeyHex: author,
          kind: kind,
          relays: List<String>.unmodifiable(relays),
        );

      case 'naddr':
        final tlvs = _parseTlv(bytes);
        if (tlvs == null) return null;
        String? identifier;
        String? author;
        int? kind;
        final relays = <String>[];
        for (final entry in tlvs) {
          if (entry.type == 0) {
            identifier ??= utf8.decode(entry.value, allowMalformed: true);
          } else if (entry.type == 1) {
            final r = utf8.decode(entry.value, allowMalformed: true).trim();
            if (r.isNotEmpty) relays.add(r);
          } else if (entry.type == 2 && entry.value.length == 32) {
            author ??= _bytesToHex(entry.value);
          } else if (entry.type == 3 && entry.value.length == 4) {
            kind ??= ByteData.sublistView(entry.value).getUint32(0, Endian.big);
          }
        }
        if (identifier == null ||
            identifier.isEmpty ||
            author == null ||
            kind == null) {
          return null;
        }
        return DecodedNip19(
          prefix: 'naddr',
          pubKeyHex: author,
          kind: kind,
          coordinate: AddressableCoordinate(
            kind: kind,
            pubkey: author,
            identifier: identifier,
          ),
          relays: List<String>.unmodifiable(relays),
        );

      default:
        return null;
    }
  }

  static List<({int type, Uint8List value})>? _parseTlv(Uint8List bytes) {
    final result = <({int type, Uint8List value})>[];
    var offset = 0;
    while (offset < bytes.length) {
      if (offset + 2 > bytes.length) return null;
      final type = bytes[offset];
      final length = bytes[offset + 1];
      offset += 2;
      if (offset + length > bytes.length) return null;
      result.add((
        type: type,
        value: Uint8List.sublistView(bytes, offset, offset + length),
      ));
      offset += length;
    }
    return result;
  }

  static String? _bech32Encode(String hrp, Uint8List bytes) {
    final data5 = _convertBits(bytes, 8, 5, pad: true);
    if (data5 == null) return null;
    final checksum = _createChecksum(hrp, data5);
    final combined = <int>[...data5, ...checksum];
    final buf = StringBuffer('$hrp' '1');
    for (final value in combined) {
      buf.write(_charset[value]);
    }
    return buf.toString();
  }

  static ({String hrp, Uint8List bytes})? _bech32Decode(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length < 8 || trimmed.length > 2048) return null;

    var hasLower = false;
    var hasUpper = false;
    for (final code in trimmed.codeUnits) {
      if (code < 33 || code > 126) return null;
      if (code >= 97 && code <= 122) hasLower = true;
      if (code >= 65 && code <= 90) hasUpper = true;
    }
    if (hasLower && hasUpper) return null;

    final lower = trimmed.toLowerCase();
    final sep = lower.lastIndexOf('1');
    if (sep < 1 || sep + 7 > lower.length) return null;

    final hrp = lower.substring(0, sep);
    final dataPart = lower.substring(sep + 1);
    final values = <int>[];
    for (var i = 0; i < dataPart.length; i++) {
      final idx = _charset.indexOf(dataPart[i]);
      if (idx < 0) return null;
      values.add(idx);
    }

    if (!_verifyChecksum(hrp, values)) return null;
    final payload5 = values.sublist(0, values.length - 6);
    final bytes = _convertBits(payload5, 5, 8, pad: false);
    if (bytes == null) return null;
    return (hrp: hrp, bytes: Uint8List.fromList(bytes));
  }

  static int _polymod(List<int> values) {
    var chk = 1;
    for (final v in values) {
      final b = chk >> 25;
      chk = ((chk & 0x1ffffff) << 5) ^ v;
      for (var i = 0; i < 5; i++) {
        if (((b >> i) & 1) != 0) {
          chk ^= _generator[i];
        }
      }
    }
    return chk;
  }

  static List<int> _hrpExpand(String hrp) {
    final result = <int>[];
    for (final code in hrp.codeUnits) {
      result.add(code >> 5);
    }
    result.add(0);
    for (final code in hrp.codeUnits) {
      result.add(code & 31);
    }
    return result;
  }

  static bool _verifyChecksum(String hrp, List<int> data) =>
      _polymod(<int>[..._hrpExpand(hrp), ...data]) == 1;

  static List<int> _createChecksum(String hrp, List<int> data) {
    final values = <int>[..._hrpExpand(hrp), ...data, 0, 0, 0, 0, 0, 0];
    final mod = _polymod(values) ^ 1;
    return List<int>.generate(6, (i) => (mod >> (5 * (5 - i))) & 31);
  }

  static List<int>? _convertBits(
    List<int> data,
    int fromBits,
    int toBits, {
    required bool pad,
  }) {
    var acc = 0;
    var bits = 0;
    final result = <int>[];
    final maxv = (1 << toBits) - 1;

    for (final value in data) {
      if (value < 0 || (value >> fromBits) != 0) return null;
      acc = (acc << fromBits) | value;
      bits += fromBits;
      while (bits >= toBits) {
        bits -= toBits;
        result.add((acc >> bits) & maxv);
      }
    }

    if (pad) {
      if (bits > 0) {
        result.add((acc << (toBits - bits)) & maxv);
      }
    } else if (bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0) {
      return null;
    }

    return result;
  }

  static Uint8List? _hexToBytes(String hex) {
    final clean = hex.trim().toLowerCase();
    if (clean.length.isOdd || clean.isEmpty) return null;
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      final byte = int.tryParse(clean.substring(i * 2, i * 2 + 2), radix: 16);
      if (byte == null) return null;
      out[i] = byte;
    }
    return out;
  }

  static String _bytesToHex(Uint8List bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}

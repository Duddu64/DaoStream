import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Chaveiro em memória para chaves simétricas rotacionadas do catálogo DaoStream
/// entregues pelo Gateway (Cloudflare Worker autenticado via NIP-98).
class CatalogKeyRing {
  final Map<String, Uint8List> _keysById = <String, Uint8List>{};
  String? _activeKeyId;

  CatalogKeyRing({Map<String, Uint8List>? initialKeys, String? activeKeyId}) {
    if (initialKeys != null) {
      for (final entry in initialKeys.entries) {
        if (entry.value.length == 32) {
          _keysById[entry.key] = Uint8List.fromList(entry.value);
        }
      }
    }
    _activeKeyId = activeKeyId;
  }

  String? get activeKeyId => _activeKeyId;
  Set<String> get keyIds => Set<String>.unmodifiable(_keysById.keys);
  bool get isEmpty => _keysById.isEmpty;

  Uint8List? keyFor(String keyId) => _keysById[keyId.trim()];

  bool hasKey(String keyId) => _keysById.containsKey(keyId.trim());

  /// Atualiza o chaveiro a partir de um mapa `{ "kid": "<base64-32-bytes>" }`.
  int upsertBase64Keys(Map<String, String> keysB64, {String? activeKeyId}) {
    var added = 0;
    for (final entry in keysB64.entries) {
      final kid = entry.key.trim();
      if (kid.isEmpty) continue;
      try {
        final bytes = base64Decode(entry.value.trim());
        if (bytes.length != 32) continue;
        _keysById[kid] = Uint8List.fromList(bytes);
        added++;
      } catch (_) {
        // Ignora chave malformada sem derrubar o chaveiro.
      }
    }
    if (activeKeyId != null && activeKeyId.trim().isNotEmpty) {
      _activeKeyId = activeKeyId.trim();
    }
    return added;
  }

  void clear() {
    _keysById.clear();
    _activeKeyId = null;
  }
}

/// Envelope criptográfico autenticado (**AES-256-GCM**) para eventos de catálogo
/// (`kind: 35001`, `35002`, `35004`) publicados em relays públicos.
///
/// - Usa AAD = `"<kind>:<pubkey_hex>:<d_tag>"` para impedir transplante/replay
///   de payloads entre obras ou autores diferentes.
/// - Compatível byte-a-byte com **WebCrypto (`AES-GCM`)** no Cloudflare Workers
///   e **`cryptography.hazmat.primitives.ciphers.aead.AESGCM`** em Python (`DaoStreamBot`).
abstract final class CatalogEnvelopeCrypto {
  static const String schemeTagName = 'enc';
  static const String schemeTagValue = 'daostream.aes256gcm.v1';
  static const String algorithm = 'aes-256-gcm';
  static const int _nonceLengthBytes = 12;
  static const int _macSizeBits = 128;

  static Uint8List buildAad({
    required int kind,
    required String pubKeyHex,
    required String dTag,
  }) => Uint8List.fromList(
    utf8.encode('$kind:${pubKeyHex.trim().toLowerCase()}:${dTag.trim()}'),
  );

  static bool isEncryptedTags(List<List<String>>? tags) {
    if (tags == null) return false;
    for (final tag in tags) {
      if (tag.length >= 2 &&
          tag[0] == schemeTagName &&
          tag[1].trim() == schemeTagValue) {
        return true;
      }
    }
    return false;
  }

  /// Cifra um mapa JSON em envelope `daostream.aes256gcm.v1`.
  static String encryptJson({
    required Map<String, dynamic> payload,
    required Uint8List keyBytes,
    required String keyId,
    required int kind,
    required String pubKeyHex,
    required String dTag,
    Uint8List? nonceOverride,
  }) {
    if (keyBytes.length != 32) {
      throw ArgumentError('AES-256-GCM requer chave de exatamente 32 bytes.');
    }
    final nonce = nonceOverride ?? _randomBytes(_nonceLengthBytes);
    if (nonce.length != _nonceLengthBytes) {
      throw ArgumentError('Nonce GCM deve ter exatamente 12 bytes.');
    }

    final aad = buildAad(kind: kind, pubKeyHex: pubKeyHex, dTag: dTag);
    final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(payload)));

    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(KeyParameter(keyBytes), _macSizeBits, nonce, aad),
      );
    final ciphertextWithTag = cipher.process(plaintext);

    return jsonEncode(<String, dynamic>{
      'v': 1,
      'alg': algorithm,
      'kid': keyId.trim(),
      'nonce': base64Encode(nonce),
      'ct': base64Encode(ciphertextWithTag),
    });
  }

  /// Tenta descriptografar e autenticar um envelope JSON usando [keyRing].
  /// Retorna `null` caso a chave `kid` não esteja disponível ou o MAC GCM falhe.
  static Map<String, dynamic>? tryDecryptJson({
    required String envelopeJson,
    required CatalogKeyRing keyRing,
    required int kind,
    required String pubKeyHex,
    required String dTag,
  }) {
    if (envelopeJson.trim().isEmpty || keyRing.isEmpty) return null;
    try {
      final decoded = jsonDecode(envelopeJson);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['v'] != 1 || decoded['alg'] != algorithm) return null;

      final kid = decoded['kid'];
      final nonceRaw = decoded['nonce'];
      final ctRaw = decoded['ct'];
      if (kid is! String || nonceRaw is! String || ctRaw is! String) {
        return null;
      }

      final keyBytes = keyRing.keyFor(kid);
      if (keyBytes == null || keyBytes.length != 32) return null;

      final nonce = base64Decode(nonceRaw);
      final ciphertextWithTag = base64Decode(ctRaw);
      if (nonce.length != _nonceLengthBytes || ciphertextWithTag.length < 16) {
        return null;
      }

      final aad = buildAad(kind: kind, pubKeyHex: pubKeyHex, dTag: dTag);
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(KeyParameter(keyBytes), _macSizeBits, nonce, aad),
        );
      final plaintext = cipher.process(Uint8List.fromList(ciphertextWithTag));
      final payload = jsonDecode(utf8.decode(plaintext));
      return payload is Map<String, dynamic> ? payload : null;
    } catch (_) {
      return null;
    }
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }
}

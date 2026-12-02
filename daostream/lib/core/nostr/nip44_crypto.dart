import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/ecc/curves/secp256k1.dart';
import 'package:pointycastle/stream/chacha7539.dart';

import 'nostr_parsers.dart';

/// Implementação da especificação **NIP-44 v2** (Versioned Encryption):
/// - ECDH secp256k1 (x-only shared secret)
/// - HKDF-SHA256 (`salt = "nip44-v2"`)
/// - Padding determinístico em potências de 2 (`calcPaddedLen`)
/// - ChaCha20 (RFC 7539 / IETF, IV 12 bytes)
/// - HMAC-SHA256 com verificação em tempo constante
abstract final class Nip44Crypto {
  static const int version = 2;
  static const int minPlaintextSize = 1;
  static const int maxPlaintextSize = 65535;
  static final Uint8List _saltV2 = Uint8List.fromList(utf8.encode('nip44-v2'));
  static final ECCurve_secp256k1 _secp256k1 = ECCurve_secp256k1();
  static final Random _secureRandom = Random.secure();

  /// Calcula a chave de conversação (32 bytes) compartilhada entre
  /// [privateKeyHex] e a chave pública x-only [peerPubKeyHex].
  static Uint8List getConversationKey({
    required String privateKeyHex,
    required String peerPubKeyHex,
  }) {
    if (!isValidHex64(privateKeyHex) || !isValidHex64(peerPubKeyHex)) {
      throw const FormatException('Chaves hex de 64 caracteres obrigatórias para NIP-44.');
    }

    final privScalar = BigInt.parse(privateKeyHex, radix: 16);
    if (privScalar <= BigInt.zero || privScalar >= _secp256k1.n) {
      throw const FormatException('Escalar de chave privada fora do intervalo secp256k1.');
    }

    final peerXBytes = _hexToBytes(peerPubKeyHex);
    final compressed = Uint8List(33)
      ..[0] = 0x02
      ..setRange(1, 33, peerXBytes);

    final peerPoint = _secp256k1.curve.decodePoint(compressed);
    if (peerPoint == null || peerPoint.isInfinity) {
      throw const FormatException('Ponto público secp256k1 inválido.');
    }

    final sharedPoint = peerPoint * privScalar;
    if (sharedPoint == null || sharedPoint.isInfinity || sharedPoint.x == null) {
      throw const FormatException('Falha ao derivar segredo compartilhado ECDH.');
    }

    final sharedX = _bigIntTo32Bytes(sharedPoint.x!.toBigInteger()!);
    return _hkdfExtract(_saltV2, sharedX);
  }

  /// Cifra [plaintext] usando NIP-44 v2 e retorna o payload Base64.
  static String encrypt({
    required String plaintext,
    required Uint8List conversationKey,
    Uint8List? nonceOverride,
  }) {
    if (conversationKey.length != 32) {
      throw ArgumentError('conversationKey deve ter exatamente 32 bytes.');
    }

    final nonce = nonceOverride ?? _randomBytes(32);
    if (nonce.length != 32) {
      throw ArgumentError('nonce NIP-44 deve ter exatamente 32 bytes.');
    }

    final keys = _getMessageKeys(conversationKey, nonce);
    final padded = _pad(plaintext);
    final ciphertext = _chacha20(keys.chachaKey, keys.chachaNonce, padded);
    final mac = _hmacAad(keys.hmacKey, ciphertext, nonce);

    final out = Uint8List(1 + 32 + ciphertext.length + 32);
    out[0] = version;
    out.setRange(1, 33, nonce);
    out.setRange(33, 33 + ciphertext.length, ciphertext);
    out.setRange(33 + ciphertext.length, out.length, mac);
    return base64Encode(out);
  }

  /// Decifra um payload NIP-44 v2 em Base64, validando versão, MAC em tempo
  /// constante e integridade do padding.
  static String decrypt({
    required String payload,
    required Uint8List conversationKey,
  }) {
    if (conversationKey.length != 32) {
      throw ArgumentError('conversationKey deve ter exatamente 32 bytes.');
    }
    if (payload.isEmpty || payload.startsWith('#')) {
      throw const FormatException('Payload NIP-44 não suportado ou vazio.');
    }
    if (payload.length < 132 || payload.length > 87472) {
      throw const FormatException('Tamanho de payload NIP-44 inválido.');
    }

    final data = base64Decode(payload);
    if (data.length < 99 || data.length > 65603) {
      throw const FormatException('Tamanho decodificado NIP-44 inválido.');
    }
    if (data[0] != version) {
      throw FormatException('Versão NIP-44 não suportada: ${data[0]}');
    }

    final nonce = Uint8List.sublistView(data, 1, 33);
    final ciphertext = Uint8List.sublistView(data, 33, data.length - 32);
    final mac = Uint8List.sublistView(data, data.length - 32);

    final keys = _getMessageKeys(conversationKey, nonce);
    final expectedMac = _hmacAad(keys.hmacKey, ciphertext, nonce);
    if (!_constantTimeEquals(mac, expectedMac)) {
      throw const FormatException('MAC NIP-44 inválido (dados adulterados ou chave incorreta).');
    }

    final padded = _chacha20(keys.chachaKey, keys.chachaNonce, ciphertext);
    return _unpad(padded);
  }

  /// Fórmula oficial NIP-44 v2 para tamanho com padding.
  static int calcPaddedLen(int unpaddedLen) {
    if (unpaddedLen < minPlaintextSize || unpaddedLen > maxPlaintextSize) {
      throw RangeError.range(unpaddedLen, minPlaintextSize, maxPlaintextSize);
    }
    if (unpaddedLen <= 32) return 32;
    final nextPower = 1 << (unpaddedLen - 1).bitLength;
    final chunk = nextPower <= 256 ? 32 : nextPower ~/ 8;
    return chunk * (((unpaddedLen - 1) ~/ chunk) + 1);
  }

  static Uint8List _pad(String plaintext) {
    final unpadded = Uint8List.fromList(utf8.encode(plaintext));
    final len = unpadded.length;
    if (len < minPlaintextSize || len > maxPlaintextSize) {
      throw FormatException(
        'Tamanho do texto fora do limite NIP-44 ($minPlaintextSize..$maxPlaintextSize bytes).',
      );
    }
    final paddedLen = calcPaddedLen(len);
    final out = Uint8List(2 + paddedLen);
    out[0] = (len >> 8) & 0xff;
    out[1] = len & 0xff;
    out.setRange(2, 2 + len, unpadded);
    return out;
  }

  static String _unpad(Uint8List padded) {
    if (padded.length < 34) {
      throw const FormatException('Buffer com padding NIP-44 inválido.');
    }
    final unpaddedLen = (padded[0] << 8) | padded[1];
    if (unpaddedLen < minPlaintextSize || unpaddedLen > maxPlaintextSize) {
      throw const FormatException('Comprimento interno NIP-44 inválido.');
    }
    final expectedTotal = 2 + calcPaddedLen(unpaddedLen);
    if (padded.length != expectedTotal) {
      throw const FormatException('Padding NIP-44 inconsistente.');
    }
    for (var i = 2 + unpaddedLen; i < padded.length; i++) {
      if (padded[i] != 0) {
        throw const FormatException('Bytes de padding NIP-44 não zerados.');
      }
    }
    return utf8.decode(Uint8List.sublistView(padded, 2, 2 + unpaddedLen));
  }

  static ({Uint8List chachaKey, Uint8List chachaNonce, Uint8List hmacKey})
  _getMessageKeys(Uint8List conversationKey, Uint8List nonce) {
    final expanded = _hkdfExpand(conversationKey, nonce, 76);
    return (
      chachaKey: Uint8List.sublistView(expanded, 0, 32),
      chachaNonce: Uint8List.sublistView(expanded, 32, 44),
      hmacKey: Uint8List.sublistView(expanded, 44, 76),
    );
  }

  static Uint8List _hkdfExtract(Uint8List salt, Uint8List ikm) {
    final hmac = crypto.Hmac(crypto.sha256, salt);
    return Uint8List.fromList(hmac.convert(ikm).bytes);
  }

  static Uint8List _hkdfExpand(Uint8List prk, Uint8List info, int length) {
    const hashLen = 32;
    final n = (length + hashLen - 1) ~/ hashLen;
    final okm = Uint8List(n * hashLen);
    var previous = Uint8List(0);
    final hmac = crypto.Hmac(crypto.sha256, prk);

    for (var i = 1; i <= n; i++) {
      final input = Uint8List(previous.length + info.length + 1)
        ..setRange(0, previous.length, previous)
        ..setRange(previous.length, previous.length + info.length, info)
        ..[previous.length + info.length] = i;
      previous = Uint8List.fromList(hmac.convert(input).bytes);
      okm.setRange((i - 1) * hashLen, i * hashLen, previous);
    }

    return Uint8List.sublistView(okm, 0, length);
  }

  static Uint8List _hmacAad(
    Uint8List key,
    Uint8List message,
    Uint8List aad,
  ) {
    final combined = Uint8List(aad.length + message.length)
      ..setRange(0, aad.length, aad)
      ..setRange(aad.length, aad.length + message.length, message);
    final hmac = crypto.Hmac(crypto.sha256, key);
    return Uint8List.fromList(hmac.convert(combined).bytes);
  }

  static Uint8List _chacha20(
    Uint8List key,
    Uint8List nonce,
    Uint8List input,
  ) {
    final cipher = ChaCha7539Engine()
      ..init(true, ParametersWithIV<KeyParameter>(KeyParameter(key), nonce));
    final output = Uint8List(input.length);
    cipher.processBytes(input, 0, input.length, output, 0);
    return output;
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static Uint8List _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  static Uint8List _hexToBytes(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static Uint8List _bigIntTo32Bytes(BigInt value) {
    final hex = value.toRadixString(16).padLeft(64, '0');
    return _hexToBytes(hex);
  }
}

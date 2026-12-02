import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../domain/services/nostr_signer.dart';

/// Signer nativo Android segundo **NIP-55 (Android Signer Application — ex.: Amber)**.
///
/// A chave privada permanece integralmente no app assinador externo; o DaoStream
/// solicita apenas operações via Intent `nostrsigner:` através do MethodChannel.
class Nip55AndroidSigner implements NostrSigner {
  static const String channelName = 'app.daostream/nip55';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;
  final Nostr _nostr;
  final bool _enforceAndroidPlatform;

  String? _cachedPubKeyHex;
  String? _signerPackage;

  Nip55AndroidSigner({
    MethodChannel? channel,
    Nostr? nostr,
    bool enforceAndroidPlatform = true,
  }) : _channel = channel ?? defaultChannel,
       _nostr = nostr ?? Nostr.instance,
       _enforceAndroidPlatform = enforceAndroidPlatform;

  static Future<bool> isAvailable({
    MethodChannel? channel,
    bool enforceAndroidPlatform = true,
  }) async {
    if (enforceAndroidPlatform &&
        (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
      return false;
    }
    try {
      final installed = await (channel ?? defaultChannel).invokeMethod<bool>(
        'isSignerInstalled',
      );
      return installed == true;
    } catch (_) {
      return false;
    }
  }

  void _ensurePlatformSupported() {
    if (_enforceAndroidPlatform &&
        (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
      throw UnsupportedError(
        'NIP-55 (Amber) está disponível apenas em dispositivos Android.',
      );
    }
  }

  @override
  Future<String> getPublicKey() async {
    if (_cachedPubKeyHex != null) return _cachedPubKeyHex!;
    _ensurePlatformSupported();

    final response = await _invokeRequest(
      type: 'get_public_key',
      payload: '',
      permissions: jsonEncode([
        {'type': 'sign_event'},
        {'type': 'nip44_encrypt'},
        {'type': 'nip44_decrypt'},
      ]),
    );

    final rawKey = (response['result'] ?? '').trim();
    final hexKey = rawKey.startsWith('npub1')
        ? _nostr.services.bech32.decodeNpubKeyToPublicKey(rawKey).toLowerCase()
        : rawKey.toLowerCase();

    if (!isValidHex64(hexKey)) {
      throw const FormatException(
        'Assinador NIP-55 retornou chave pública inválida.',
      );
    }

    _cachedPubKeyHex = hexKey;
    final pkg = response['package']?.trim();
    if (pkg != null && pkg.isNotEmpty) {
      _signerPackage = pkg;
    }
    return _cachedPubKeyHex!;
  }

  @override
  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  }) async {
    _ensurePlatformSupported();
    final pubkey = await getPublicKey();
    final created = (createdAt ?? DateTime.now()).toUtc();
    final eventId = NostrEvent.getEventId(
      kind: kind,
      content: content,
      createdAt: created,
      tags: tags,
      pubkey: pubkey,
    );

    final unsignedPayload = jsonEncode(<String, dynamic>{
      'id': eventId,
      'pubkey': pubkey,
      'created_at': created.millisecondsSinceEpoch ~/ 1000,
      'kind': kind,
      'tags': tags,
      'content': content,
    });

    final response = await _invokeRequest(
      type: 'sign_event',
      payload: unsignedPayload,
      currentUser: pubkey,
    );

    final signedEventRaw = response['event']?.trim();
    if (signedEventRaw != null && signedEventRaw.isNotEmpty) {
      final decoded = jsonDecode(signedEventRaw);
      if (decoded is Map<String, dynamic>) {
        return NostrEvent(
          id: decoded['id'] as String? ?? eventId,
          kind: (decoded['kind'] as num?)?.toInt() ?? kind,
          pubkey: (decoded['pubkey'] as String? ?? pubkey).toLowerCase(),
          content: decoded['content'] as String? ?? content,
          sig: decoded['sig'] as String?,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            ((decoded['created_at'] as num?)?.toInt() ??
                    (created.millisecondsSinceEpoch ~/ 1000)) *
                1000,
            isUtc: true,
          ),
          tags: (decoded['tags'] as List? ?? tags)
              .whereType<List>()
              .map((t) => t.map((e) => e.toString()).toList(growable: false))
              .toList(growable: false),
        );
      }
    }

    final sig = response['result']?.trim();
    if (!isValidHex128(sig)) {
      throw const FormatException(
        'Assinador NIP-55 não retornou assinatura ou evento assinado válido.',
      );
    }

    return NostrEvent(
      id: eventId,
      kind: kind,
      pubkey: pubkey,
      content: content,
      sig: sig,
      createdAt: created,
      tags: tags,
    );
  }

  @override
  Future<String> nip44Encrypt(String peerPubKey, String plaintext) async {
    _ensurePlatformSupported();
    final currentUser = await getPublicKey();
    final response = await _invokeRequest(
      type: 'nip44_encrypt',
      payload: plaintext,
      currentUser: currentUser,
      peerPubKey: peerPubKey.toLowerCase(),
    );
    final result = response['result'];
    if (result == null || result.isEmpty) {
      throw const FormatException('NIP-55 nip44_encrypt retornou vazio.');
    }
    return result;
  }

  @override
  Future<String> nip44Decrypt(String peerPubKey, String ciphertext) async {
    _ensurePlatformSupported();
    final currentUser = await getPublicKey();
    final response = await _invokeRequest(
      type: 'nip44_decrypt',
      payload: ciphertext,
      currentUser: currentUser,
      peerPubKey: peerPubKey.toLowerCase(),
    );
    final result = response['result'];
    if (result == null) {
      throw const FormatException('NIP-55 nip44_decrypt retornou nulo.');
    }
    return result;
  }

  Future<Map<String, String?>> _invokeRequest({
    required String type,
    required String payload,
    String? currentUser,
    String? peerPubKey,
    String? permissions,
  }) async {
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'requestSigner',
      <String, Object?>{
        'type': type,
        'payload': payload,
        'current_user': ?currentUser,
        'pubKey': ?peerPubKey,
        if (_signerPackage != null) 'package': _signerPackage,
        'permissions': ?permissions,
      },
    );
    if (raw == null) {
      throw StateError('Resposta vazia do assinador NIP-55.');
    }
    return raw.map((k, v) => MapEntry(k.toString(), v?.toString()));
  }
}

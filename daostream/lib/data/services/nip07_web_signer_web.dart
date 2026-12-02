import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dart_nostr/dart_nostr.dart';

import '../../domain/services/nostr_signer.dart';

@JS('window.nostr')
external JSObject? get _windowNostr;

bool isNip07ExtensionAvailable() => _windowNostr != null;

NostrSigner createNip07WebSigner() {
  if (!isNip07ExtensionAvailable()) {
    throw StateError(
      'Nenhuma extensão NIP-07 (window.nostr) detectada no navegador.',
    );
  }
  return _Nip07BrowserSigner();
}

class _Nip07BrowserSigner implements NostrSigner {
  JSObject get _nostr {
    final obj = _windowNostr;
    if (obj == null) {
      throw StateError('Extensão NIP-07 não encontrada em window.nostr.');
    }
    return obj;
  }

  @override
  Future<String> getPublicKey() async {
    final promise = _nostr.callMethod<JSPromise<JSString>>('getPublicKey'.toJS);
    final result = await promise.toDart;
    return result.toDart.toLowerCase();
  }

  @override
  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  }) async {
    final ts = (createdAt ?? DateTime.now()).toUtc().millisecondsSinceEpoch ~/
        1000;
    final unsigned = <String, Object?>{
      'kind': kind,
      'content': content,
      'tags': tags,
      'created_at': ts,
    }.jsify();

    final promise = _nostr.callMethod<JSPromise<JSAny?>>(
      'signEvent'.toJS,
      unsigned,
    );
    final signedJs = await promise.toDart;
    final signed = signedJs.dartify();
    if (signed is! Map) {
      throw const FormatException('Extensão NIP-07 retornou evento inválido.');
    }

    return NostrEvent(
      id: signed['id'] as String?,
      kind: (signed['kind'] as num?)?.toInt(),
      pubkey: signed['pubkey'] as String,
      content: signed['content'] as String?,
      sig: signed['sig'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        ((signed['created_at'] as num?)?.toInt() ?? ts) * 1000,
        isUtc: true,
      ),
      tags: (signed['tags'] as List? ?? const [])
          .whereType<List>()
          .map((t) => t.map((e) => e.toString()).toList(growable: false))
          .toList(growable: false),
    );
  }

  @override
  Future<String> nip44Encrypt(String peerPubKey, String plaintext) async {
    final nip44 = _nostr.getProperty<JSObject?>('nip44'.toJS);
    if (nip44 == null) {
      throw UnsupportedError('Extensão NIP-07 instalada não suporta nip44.');
    }
    final promise = nip44.callMethod<JSPromise<JSString>>(
      'encrypt'.toJS,
      peerPubKey.toJS,
      plaintext.toJS,
    );
    return (await promise.toDart).toDart;
  }

  @override
  Future<String> nip44Decrypt(String peerPubKey, String ciphertext) async {
    final nip44 = _nostr.getProperty<JSObject?>('nip44'.toJS);
    if (nip44 == null) {
      throw UnsupportedError('Extensão NIP-07 instalada não suporta nip44.');
    }
    final promise = nip44.callMethod<JSPromise<JSString>>(
      'decrypt'.toJS,
      peerPubKey.toJS,
      ciphertext.toJS,
    );
    return (await promise.toDart).toDart;
  }
}

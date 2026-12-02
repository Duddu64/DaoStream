import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nip44_crypto.dart';

/// Contrato de assinatura NOSTR para isolar chaves privadas da camada de rede/UI.
///
/// Backends suportados:
/// - [LocalNostrSigner] (armazenamento seguro nativo + NIP-44 v2 local)
/// - `Nip46BunkerSigner` (Nostr Connect / `bunker://` remoto)
/// - `Nip07WebSigner` (`window.nostr` no browser Flutter Web)
abstract interface class NostrSigner {
  Future<String> getPublicKey();

  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  });

  /// Criptografia NIP-44 v2 (usada em progresso privado `kind: 30078` e NIP-46/17).
  Future<String> nip44Encrypt(String peerPubKey, String plaintext);

  /// Descriptografia NIP-44 v2.
  Future<String> nip44Decrypt(String peerPubKey, String ciphertext);
}

/// Implementação local que encapsula o [NostrKeyPairs] sem expor a chave privada.
class LocalNostrSigner implements NostrSigner {
  final NostrKeyPairs _keyPairs;

  LocalNostrSigner(this._keyPairs);

  @override
  Future<String> getPublicKey() async => _keyPairs.public;

  @override
  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  }) async {
    return NostrEvent.fromPartialData(
      kind: kind,
      content: content,
      keyPairs: _keyPairs,
      tags: tags,
      createdAt: createdAt,
    );
  }

  @override
  Future<String> nip44Encrypt(String peerPubKey, String plaintext) async {
    final conversationKey = Nip44Crypto.getConversationKey(
      privateKeyHex: _keyPairs.private,
      peerPubKeyHex: peerPubKey,
    );
    return Nip44Crypto.encrypt(
      plaintext: plaintext,
      conversationKey: conversationKey,
    );
  }

  @override
  Future<String> nip44Decrypt(String peerPubKey, String ciphertext) async {
    final conversationKey = Nip44Crypto.getConversationKey(
      privateKeyHex: _keyPairs.private,
      peerPubKeyHex: peerPubKey,
    );
    return Nip44Crypto.decrypt(
      payload: ciphertext,
      conversationKey: conversationKey,
    );
  }
}

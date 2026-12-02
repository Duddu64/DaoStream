import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../domain/services/nostr_signer.dart';

/// Serviço de autenticação e cofre local de identidade NOSTR.
///
/// Boas práticas aplicadas:
/// - Expõe [NostrSigner] em vez de trafegar [NostrKeyPairs] com chave privada pela app;
/// - Bloqueia persistência de chave privada no browser (`kIsWeb`), onde NIP-07/NIP-46
///   devem ser usados para evitar exposição a XSS;
/// - Desabilita sincronização iCloud no iOS (`synchronizable: false`).
class AuthService {
  static const String _privateKeyStorageKey = 'daostream_nostr_private_key';

  final FlutterSecureStorage _storage;
  final Nostr _nostr;
  final bool _isWeb;

  AuthService(
    this._nostr, {
    FlutterSecureStorage? storage,
    bool? isWeb,
  }) : _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(resetOnError: true),
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.first_unlock_this_device,
               synchronizable: false,
             ),
           ),
       _isWeb = isWeb ?? kIsWeb;

  void _ensureNativeKeyVaultAllowed() {
    if (_isWeb) {
      throw UnsupportedError(
        'Armazenamento local de chave privada é bloqueado no Web por risco de XSS. '
        'Utilize NIP-07 (extensão de navegador) ou NIP-46 (Nostr Connect / Bunker).',
      );
    }
  }

  /// Gera uma nova conta local, persiste a chave privada no cofre nativo e retorna o [NostrSigner].
  Future<NostrSigner> generateAndSaveAccount() async {
    _ensureNativeKeyVaultAllowed();
    final keyPair = _nostr.services.keys.generateKeyPair();
    await _storage.write(key: _privateKeyStorageKey, value: keyPair.private);
    return LocalNostrSigner(keyPair);
  }

  /// Importa uma conta a partir de `nsec1...` (NIP-19) ou hex 64 caracteres.
  Future<NostrSigner> importAccount(String nsecOrHex) async {
    _ensureNativeKeyVaultAllowed();
    final trimmed = nsecOrHex.trim();
    final privateKeyHex = trimmed.startsWith('nsec1')
        ? Nip19Helper.tryDecodeNsec(trimmed, nostr: _nostr)
        : (isValidHex64(trimmed) ? trimmed.toLowerCase() : null);

    if (privateKeyHex == null ||
        !_nostr.services.keys.isValidPrivateKey(privateKeyHex)) {
      throw const FormatException(
        'Chave privada inválida. Informe um nsec1... válido (NIP-19).',
      );
    }

    final keyPair = _nostr.services.keys.generateKeyPairFromExistingPrivateKey(
      privateKeyHex,
    );
    await _storage.write(key: _privateKeyStorageKey, value: keyPair.private);
    return LocalNostrSigner(keyPair);
  }

  /// Retorna o [NostrSigner] ativo, ou `null` caso não haja conta local salva.
  Future<NostrSigner?> getActiveSigner() async {
    if (_isWeb) return null;
    final privateKey = await _storage.read(key: _privateKeyStorageKey);
    if (privateKey == null ||
        !_nostr.services.keys.isValidPrivateKey(privateKey)) {
      return null;
    }

    final keyPair = _nostr.services.keys.generateKeyPairFromExistingPrivateKey(
      privateKey,
    );
    return LocalNostrSigner(keyPair);
  }

  /// Exporta o `nsec1...` exclusivamente sob ação explícita de backup do usuário.
  Future<String?> exportNsecForBackup() async {
    _ensureNativeKeyVaultAllowed();
    final privateKey = await _storage.read(key: _privateKeyStorageKey);
    if (privateKey == null || !isValidHex64(privateKey)) return null;
    return Nip19Helper.tryEncodeNsec(privateKey, nostr: _nostr);
  }

  Future<void> logout() async {
    if (_isWeb) return;
    await _storage.delete(key: _privateKeyStorageKey);
  }
}

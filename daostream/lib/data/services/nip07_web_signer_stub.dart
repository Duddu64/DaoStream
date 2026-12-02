import '../../domain/services/nostr_signer.dart';

bool isNip07ExtensionAvailable() => false;

NostrSigner createNip07WebSigner() {
  throw UnsupportedError(
    'NIP-07 (window.nostr) está disponível apenas em builds Flutter Web.',
  );
}

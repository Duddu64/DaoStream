import '../../domain/services/nostr_signer.dart';
import 'nip07_web_signer_stub.dart'
    if (dart.library.js_interop) 'nip07_web_signer_web.dart' as impl;

/// Verifica se existe uma extensão NIP-07 (`window.nostr`, ex.: Alby/nos2x) no navegador.
bool isNip07ExtensionAvailable() => impl.isNip07ExtensionAvailable();

/// Cria um [NostrSigner] baseado em NIP-07 no Flutter Web (sem tocar em `localStorage`).
NostrSigner createNip07WebSigner() => impl.createNip07WebSigner();

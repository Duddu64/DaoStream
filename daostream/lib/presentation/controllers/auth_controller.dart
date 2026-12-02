import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/services/nip07_web_signer.dart';
import '../../data/services/nip46_bunker_signer.dart';
import '../../data/services/nip55_android_signer.dart';
import '../../domain/services/nostr_signer.dart';

enum SignerSource { none, localVault, nip46Bunker, nip07Web, nip55Amber }

class AuthSessionState {
  final NostrSigner? signer;
  final String? pubKeyHex;
  final String? npub;
  final SignerSource source;

  const AuthSessionState({
    this.signer,
    this.pubKeyHex,
    this.npub,
    this.source = SignerSource.none,
  });

  const AuthSessionState.signedOut()
    : signer = null,
      pubKeyHex = null,
      npub = null,
      source = SignerSource.none;

  bool get isAuthenticated => signer != null && pubKeyHex != null;
}

class AuthController extends AsyncNotifier<AuthSessionState> {
  Nip46BunkerSigner? _activeBunker;

  @override
  Future<AuthSessionState> build() async {
    ref.onDispose(() {
      _activeBunker?.dispose();
    });
    final authService = ref.watch(authServiceProvider);
    final signer = await authService.getActiveSigner();
    if (signer == null) return const AuthSessionState.signedOut();
    return _sessionFromSigner(signer, SignerSource.localVault);
  }

  Future<void> createAccount() async {
    final authService = ref.read(authServiceProvider);
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final signer = await authService.generateAndSaveAccount();
      return _sessionFromSigner(signer, SignerSource.localVault);
    });
  }

  Future<void> importAccount(String nsecOrHex) async {
    final authService = ref.read(authServiceProvider);
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final signer = await authService.importAccount(nsecOrHex);
      return _sessionFromSigner(signer, SignerSource.localVault);
    });
  }

  /// Conecta via **NIP-46 (Nostr Connect / `bunker://`)** sem expor a chave privada ao app.
  Future<void> connectWithBunker(String bunkerUriRaw) async {
    final parsed = BunkerConnectionUri.tryParse(bunkerUriRaw);
    if (parsed == null) {
      state = AsyncError(
        const FormatException(
          'URI bunker:// inválida. Ex.: bunker://<pubkey>?relay=wss://...',
        ),
        StackTrace.current,
      );
      return;
    }

    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      await _activeBunker?.dispose();
      final bunker = Nip46BunkerSigner(
        connection: parsed,
        nostrDataSource: ref.read(nostrDataSourceProvider),
      );
      await bunker.connect();
      _activeBunker = bunker;
      return _sessionFromSigner(bunker, SignerSource.nip46Bunker);
    });
  }

  /// Conecta via extensão **NIP-07 (`window.nostr`)** em builds Flutter Web.
  Future<void> connectWithNip07() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final signer = createNip07WebSigner();
      return _sessionFromSigner(signer, SignerSource.nip07Web);
    });
  }

  /// Conecta via aplicativo assinador nativo Android **NIP-55 (ex.: Amber)**.
  Future<void> connectWithNip55Amber() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final signer = Nip55AndroidSigner(nostr: ref.read(nostrInstanceProvider));
      return _sessionFromSigner(signer, SignerSource.nip55Amber);
    });
  }

  Future<String?> exportNsecForBackup() {
    return ref.read(authServiceProvider).exportNsecForBackup();
  }

  Future<void> logout() async {
    await _activeBunker?.dispose();
    _activeBunker = null;
    await ref.read(authServiceProvider).logout();
    state = const AsyncData(AuthSessionState.signedOut());
  }

  Future<AuthSessionState> _sessionFromSigner(
    NostrSigner signer,
    SignerSource source,
  ) async {
    final pubKey = (await signer.getPublicKey()).toLowerCase();
    final npub = Nip19Helper.tryEncodeNpub(pubKey);
    return AuthSessionState(
      signer: signer,
      pubKeyHex: pubKey,
      npub: npub,
      source: source,
    );
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AuthSessionState>(AuthController.new);

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nip44_crypto.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/nostr_data_source.dart';

/// URI de conexão NIP-46 (`bunker://<remote-pubkey>?relay=wss://...&secret=...`).
class BunkerConnectionUri {
  final String remoteSignerPubKey;
  final List<String> relays;
  final String? secret;

  const BunkerConnectionUri({
    required this.remoteSignerPubKey,
    required this.relays,
    this.secret,
  });

  static BunkerConnectionUri? tryParse(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('bunker://')) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    final pubkey = uri.host.trim().toLowerCase();
    if (!isValidHex64(pubkey)) return null;

    final rawRelays = uri.queryParametersAll['relay'] ?? const <String>[];
    final validRelays = rawRelays
        .map((r) => r.trim())
        .where((r) => r.startsWith('wss://'))
        .toSet()
        .toList(growable: false);
    if (validRelays.isEmpty) return null;

    final secret = uri.queryParameters['secret']?.trim();
    return BunkerConnectionUri(
      remoteSignerPubKey: pubkey,
      relays: List.unmodifiable(validRelays),
      secret: (secret != null && secret.isNotEmpty) ? secret : null,
    );
  }
}

/// Signer remoto segundo **NIP-46 (Nostr Connect / Bunker)**.
///
/// A chave privada principal do usuário permanece exclusivamente no Bunker remoto
/// (ex.: nsecBunker / Amber / Frost); o DaoStream usa apenas um par efêmero local
/// cifrando o JSON-RPC com **NIP-44 v2** sobre `kind: 24133`.
class Nip46BunkerSigner implements NostrSigner {
  final BunkerConnectionUri connection;
  final INostrDataSource _nostrDataSource;
  final NostrKeyPairs _clientKeyPairs;
  final Duration _rpcTimeout;
  final Random _random = Random.secure();

  String? _cachedUserPubKey;
  StreamSubscription<NostrEvent>? _rpcSubscription;
  final Map<String, Completer<String>> _pendingRequests =
      <String, Completer<String>>{};

  Nip46BunkerSigner({
    required this.connection,
    required INostrDataSource nostrDataSource,
    NostrKeyPairs? clientKeyPairs,
    Duration rpcTimeout = const Duration(seconds: 15),
  }) : _nostrDataSource = nostrDataSource,
       _clientKeyPairs = clientKeyPairs ?? NostrKeyPairs.generate(),
       _rpcTimeout = rpcTimeout;

  String get clientPublicKey => _clientKeyPairs.public.toLowerCase();

  /// Abre a conexão com o Bunker e executa o handshake `connect`.
  Future<void> connect() async {
    await _nostrDataSource.initRelays(relaysUrl: connection.relays);
    _ensureListening();

    final params = <String>[
      connection.remoteSignerPubKey,
      if (connection.secret != null) connection.secret!,
    ];
    await _sendRpc('connect', params);
  }

  @override
  Future<String> getPublicKey() async {
    if (_cachedUserPubKey != null) return _cachedUserPubKey!;
    final result = await _sendRpc('get_public_key', const []);
    if (!isValidHex64(result)) {
      throw const FormatException(
        'Bunker retornou pubkey inválida em get_public_key.',
      );
    }
    _cachedUserPubKey = result.toLowerCase();
    return _cachedUserPubKey!;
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
    final unsignedJson = jsonEncode(<String, dynamic>{
      'kind': kind,
      'content': content,
      'tags': tags,
      'created_at': ts,
    });

    final signedRaw = await _sendRpc('sign_event', [unsignedJson]);
    final decoded = jsonDecode(signedRaw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Resposta sign_event NIP-46 inválida.');
    }

    return NostrEvent(
      id: decoded['id'] as String?,
      kind: decoded['kind'] as int?,
      pubkey: decoded['pubkey'] as String,
      content: decoded['content'] as String?,
      sig: decoded['sig'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        ((decoded['created_at'] as num?)?.toInt() ?? ts) * 1000,
        isUtc: true,
      ),
      tags: (decoded['tags'] as List? ?? const [])
          .whereType<List>()
          .map((t) => t.map((e) => e.toString()).toList(growable: false))
          .toList(growable: false),
    );
  }

  @override
  Future<String> nip44Encrypt(String peerPubKey, String plaintext) {
    return _sendRpc('nip44_encrypt', [peerPubKey.toLowerCase(), plaintext]);
  }

  @override
  Future<String> nip44Decrypt(String peerPubKey, String ciphertext) {
    return _sendRpc('nip44_decrypt', [peerPubKey.toLowerCase(), ciphertext]);
  }

  void _ensureListening() {
    if (_rpcSubscription != null) return;

    final conversationKey = Nip44Crypto.getConversationKey(
      privateKeyHex: _clientKeyPairs.private,
      peerPubKeyHex: connection.remoteSignerPubKey,
    );

    _rpcSubscription = _nostrDataSource
        .subscribeFilters([
          NostrFilter(
            kinds: const [NostrKinds.nip46NostrConnect],
            authors: [connection.remoteSignerPubKey],
            p: [clientPublicKey],
          ),
        ])
        .listen((event) {
          final content = event.content;
          if (content == null || content.isEmpty) return;

          try {
            final decrypted = Nip44Crypto.decrypt(
              payload: content,
              conversationKey: conversationKey,
            );
            final payload = jsonDecode(decrypted);
            if (payload is! Map<String, dynamic>) return;

            final id = payload['id'];
            if (id is! String) return;
            final completer = _pendingRequests.remove(id);
            if (completer == null || completer.isCompleted) return;

            final error = payload['error'];
            if (error is String && error.isNotEmpty) {
              completer.completeError(StateError('NIP-46 erro remoto: $error'));
              return;
            }

            final result = payload['result'];
            completer.complete(result?.toString() ?? '');
          } catch (_) {
            // Ignora respostas NIP-46 corrompidas ou destinadas a outra sessão.
          }
        });
  }

  Future<String> _sendRpc(String method, List<String> params) async {
    _ensureListening();
    final requestId =
        '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 20)}';

    final requestJson = jsonEncode(<String, dynamic>{
      'id': requestId,
      'method': method,
      'params': params,
    });

    final conversationKey = Nip44Crypto.getConversationKey(
      privateKeyHex: _clientKeyPairs.private,
      peerPubKeyHex: connection.remoteSignerPubKey,
    );
    final encrypted = Nip44Crypto.encrypt(
      plaintext: requestJson,
      conversationKey: conversationKey,
    );

    final completer = Completer<String>();
    _pendingRequests[requestId] = completer;

    final event = NostrEvent.fromPartialData(
      kind: NostrKinds.nip46NostrConnect,
      content: encrypted,
      keyPairs: _clientKeyPairs,
      tags: [
        ['p', connection.remoteSignerPubKey],
      ],
    );

    await _nostrDataSource.publishSignedEvent(event);

    try {
      return await completer.future.timeout(_rpcTimeout);
    } on TimeoutException {
      _pendingRequests.remove(requestId);
      throw TimeoutException(
        'Bunker NIP-46 não respondeu ao método "$method" em ${_rpcTimeout.inSeconds}s.',
      );
    }
  }

  Future<void> dispose() async {
    await _rpcSubscription?.cancel();
    _rpcSubscription = null;
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('Nip46BunkerSigner encerrado.'));
      }
    }
    _pendingRequests.clear();
  }
}

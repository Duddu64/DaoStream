import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/work.dart';
import '../../domain/services/nostr_signer.dart';

/// Cliente Blossom (BUD-01 / BUD-02 / BUD-03) para upload content-addressed
/// por SHA-256 de capas e páginas de mangá/manhwa/manhua.
class BlossomClient {
  final http.Client _httpClient;
  final Duration _timeout;
  final DateTime Function() _now;

  BlossomClient({
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 20),
    DateTime Function()? now,
  }) : _httpClient = httpClient ?? http.Client(),
       _timeout = timeout,
       _now = now ?? DateTime.now;

  String computeSha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

  /// Faz upload do blob para uma lista ordenada de servidores Blossom,
  /// retornando um [MediaAsset] pronto para serialização em tag `imeta` (NIP-92).
  Future<MediaAsset> uploadMedia({
    required Uint8List bytes,
    required String mimeType,
    required List<String> serverUrls,
    required NostrSigner signer,
    int? width,
    int? height,
    String? blurhash,
    bool mirrorToAllServers = true,
    Duration? timeoutOverride,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('Arquivo vazio não pode ser enviado ao Blossom.');
    }

    final safeServers = serverUrls
        .map(NostrUrlValidator.sanitizeHttpsUrl)
        .whereType<String>()
        .map((u) => u.replaceFirst(RegExp(r'/$'), ''))
        .toSet()
        .toList(growable: false);

    if (safeServers.isEmpty) {
      throw ArgumentError('Nenhum servidor Blossom HTTPS válido informado.');
    }

    final hash = computeSha256Hex(bytes);
    final authHeader = await _buildUploadAuthHeader(
      sha256Hex: hash,
      signer: signer,
    );

    final uploadedUrls = <String>[];
    Object? lastError;

    for (final server in safeServers) {
      try {
        final uploadUri = Uri.parse('$server/upload');
        final response = await _httpClient
            .put(
              uploadUri,
              headers: <String, String>{
                'Authorization': authHeader,
                'Content-Type': mimeType.toLowerCase(),
                'X-SHA-256': hash,
              },
              body: bytes,
            )
            .timeout(timeoutOverride ?? _timeout);

        if (response.statusCode >= 200 && response.statusCode < 300) {
          final parsedUrl = _extractUrlFromUploadResponse(
            response.body,
            fallbackServer: server,
            hash: hash,
            mimeType: mimeType,
          );
          if (parsedUrl != null && !uploadedUrls.contains(parsedUrl)) {
            uploadedUrls.add(parsedUrl);
          }
          if (!mirrorToAllServers && uploadedUrls.isNotEmpty) break;
        } else {
          lastError = StateError(
            'Blossom $server respondeu HTTP ${response.statusCode}',
          );
        }
      } catch (e) {
        lastError = e;
      }
    }

    if (uploadedUrls.isEmpty) {
      throw StateError(
        'Falha ao enviar mídia para todos os servidores Blossom. Último erro: $lastError',
      );
    }

    return MediaAsset(
      url: uploadedUrls.first,
      mimeType: mimeType.toLowerCase(),
      sha256: hash,
      width: width,
      height: height,
      blurhash: blurhash,
      fallbackUrls: List.unmodifiable(uploadedUrls.skip(1)),
    );
  }

  /// Resolve a ordem de URLs candidatas para download resiliente (URL primária ->
  /// fallbacks `imeta` -> mirrors Blossom por `<server>/<sha256>`).
  List<String> resolveCandidateUrls(
    MediaAsset asset, {
    List<String> extraBlossomServers = const [],
  }) {
    final candidates = <String>[];

    void addIfSafe(String? raw) {
      final safe = NostrUrlValidator.sanitizeHttpsUrl(raw);
      if (safe != null && !candidates.contains(safe)) {
        candidates.add(safe);
      }
    }

    addIfSafe(asset.url);
    for (final fb in asset.fallbackUrls) {
      addIfSafe(fb);
    }

    if (asset.sha256 != null && isValidHex64(asset.sha256)) {
      final ext = _extensionForMime(asset.mimeType);
      for (final server in extraBlossomServers) {
        final safeServer = NostrUrlValidator.sanitizeHttpsUrl(server);
        if (safeServer == null) continue;
        final base = safeServer.replaceFirst(RegExp(r'/$'), '');
        addIfSafe('$base/${asset.sha256}$ext');
      }
    }

    return List.unmodifiable(candidates);
  }

  Future<String> _buildUploadAuthHeader({
    required String sha256Hex,
    required NostrSigner signer,
  }) async {
    final nowUtc = _now().toUtc();
    final expiration =
        nowUtc.add(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000;

    final authEvent = await signer.signEvent(
      kind: NostrKinds.blossomAuth,
      content: 'Upload media to Blossom',
      createdAt: nowUtc,
      tags: <List<String>>[
        ['t', 'upload'],
        ['x', sha256Hex],
        ['expiration', '$expiration'],
      ],
    );

    final encoded = base64Encode(utf8.encode(jsonEncode(authEvent.toMap())));
    return 'Nostr $encoded';
  }

  String? _extractUrlFromUploadResponse(
    String body, {
    required String fallbackServer,
    required String hash,
    required String mimeType,
  }) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic> && decoded['url'] is String) {
        final safe = NostrUrlValidator.sanitizeHttpsUrl(decoded['url'] as String);
        if (safe != null) return safe;
      }
    } catch (_) {
      // Alguns servidores retornam apenas 200 sem JSON completo.
    }
    return NostrUrlValidator.sanitizeHttpsUrl(
      '$fallbackServer/$hash${_extensionForMime(mimeType)}',
    );
  }

  String _extensionForMime(String? mime) {
    switch (mime?.toLowerCase()) {
      case 'image/webp':
        return '.webp';
      case 'image/jpeg':
      case 'image/jpg':
        return '.jpg';
      case 'image/png':
        return '.png';
      case 'image/avif':
        return '.avif';
      case 'video/mp4':
        return '.mp4';
      case 'video/webm':
        return '.webm';
      default:
        return '';
    }
  }
}

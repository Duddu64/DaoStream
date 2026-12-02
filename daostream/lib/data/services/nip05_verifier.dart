import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/nostr/nostr_parsers.dart';

class Nip05VerificationResult {
  final bool isVerified;
  final List<String> relayHints;
  final DateTime checkedAt;

  const Nip05VerificationResult({
    required this.isVerified,
    this.relayHints = const [],
    required this.checkedAt,
  });
}

/// Verificador de identificadores DNS segundo a especificação NIP-05.
///
/// Regras de segurança aplicadas:
/// - Apenas `https://` público (bloqueia localhost/IPs privados);
/// - Redirecionamentos desabilitados (`followRedirects = false`, conforme NIP-05);
/// - Cache em memória com TTL para evitar abuso de rede.
class Nip05Verifier {
  final http.Client _httpClient;
  final Duration _cacheTtl;
  final Duration _timeout;
  final DateTime Function() _now;

  final Map<String, Nip05VerificationResult> _cache =
      <String, Nip05VerificationResult>{};

  Nip05Verifier({
    http.Client? httpClient,
    Duration cacheTtl = const Duration(hours: 1),
    Duration timeout = const Duration(seconds: 5),
    DateTime Function()? now,
  }) : _httpClient = httpClient ?? http.Client(),
       _cacheTtl = cacheTtl,
       _timeout = timeout,
       _now = now ?? DateTime.now;

  Future<Nip05VerificationResult> verify({
    required String nip05,
    required String expectedPubKey,
  }) async {
    final normalizedPubKey = expectedPubKey.trim().toLowerCase();
    final parsed = _parseIdentifier(nip05);
    if (parsed == null || !isValidHex64(normalizedPubKey)) {
      return Nip05VerificationResult(isVerified: false, checkedAt: _now().toUtc());
    }

    final cacheKey = '${parsed.name}@${parsed.domain}:$normalizedPubKey';
    final cached = _cache[cacheKey];
    if (cached != null &&
        _now().toUtc().difference(cached.checkedAt) < _cacheTtl) {
      return cached;
    }

    final urlStr =
        'https://${parsed.domain}/.well-known/nostr.json?name=${Uri.encodeQueryComponent(parsed.name)}';
    if (!NostrUrlValidator.isSafeHttpsUrl(urlStr)) {
      final invalid = Nip05VerificationResult(
        isVerified: false,
        checkedAt: _now().toUtc(),
      );
      _cache[cacheKey] = invalid;
      return invalid;
    }

    try {
      final request = http.Request('GET', Uri.parse(urlStr))
        ..followRedirects = false
        ..headers['Accept'] = 'application/json';

      final streamed = await _httpClient.send(request).timeout(_timeout);
      if (streamed.statusCode != 200) {
        return _storeResult(cacheKey, false);
      }

      final body = await streamed.stream.bytesToString().timeout(_timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return _storeResult(cacheKey, false);
      }

      final names = decoded['names'];
      if (names is! Map) {
        return _storeResult(cacheKey, false);
      }

      final matchedPubKey = names[parsed.name];
      if (matchedPubKey is! String ||
          matchedPubKey.toLowerCase() != normalizedPubKey) {
        return _storeResult(cacheKey, false);
      }

      final relayHints = <String>[];
      final relaysMap = decoded['relays'];
      if (relaysMap is Map && relaysMap[normalizedPubKey] is List) {
        for (final item in relaysMap[normalizedPubKey] as List) {
          if (item is String && item.trim().startsWith('wss://')) {
            relayHints.add(item.trim());
          }
        }
      }

      return _storeResult(cacheKey, true, relayHints: relayHints);
    } catch (_) {
      return _storeResult(cacheKey, false);
    }
  }

  Nip05VerificationResult _storeResult(
    String cacheKey,
    bool verified, {
    List<String> relayHints = const [],
  }) {
    final result = Nip05VerificationResult(
      isVerified: verified,
      relayHints: List.unmodifiable(relayHints),
      checkedAt: _now().toUtc(),
    );
    _cache[cacheKey] = result;
    return result;
  }

  ({String name, String domain})? _parseIdentifier(String raw) {
    final trimmed = raw.trim().toLowerCase();
    final parts = trimmed.split('@');
    if (parts.length != 2) return null;
    final name = parts[0];
    final domain = parts[1];
    if (!RegExp(r'^[a-z0-9._-]+$').hasMatch(name)) return null;
    if (domain.isEmpty || !domain.contains('.')) return null;
    return (name: name, domain: domain);
  }
}

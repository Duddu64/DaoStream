import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/observability/app_logger.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/monetization.dart';
import '../../domain/services/nostr_signer.dart';

/// Contrato plugável para provedores de anúncios na arquitetura híbrida:
/// permite usar anúncios nativos/afiliados do Cloudflare Worker hoje e plugar
/// AdMob/Play Store no futuro sem alterar as telas do app.
abstract interface class IAdProvider {
  String get providerName;

  Future<List<NativeAdItem>> fetchAds({
    required AdPlacement placement,
    String? workSlug,
  });
}

class GatewaySessionResult {
  final UserEntitlement entitlement;
  final String? activeCatalogKeyId;
  final int loadedKeysCount;

  const GatewaySessionResult({
    required this.entitlement,
    this.activeCatalogKeyId,
    this.loadedKeysCount = 0,
  });
}

/// Cliente unificado do Gateway serverless (Cloudflare Worker + D1):
/// 1. Autentica o usuário sem senha usando **NIP-98 (`kind: 27235`)**;
/// 2. Sincroniza o plano/entitlement (`free` / `plus` / `pro` + `ads_enabled`);
/// 3. Carrega chaves rotacionadas do catálogo cifrado no [CatalogKeyRing];
/// 4. Busca campanhas nativas/afiliados (`IAdProvider`) e cria links de checkout.
class GatewaySessionService implements IAdProvider {
  static const int nip98HttpAuthKind = 27235;

  final AppConfig _config;
  final CatalogKeyRing _keyRing;
  final http.Client _client;
  final AppLogger? _logger;

  GatewaySessionService({
    required AppConfig config,
    required CatalogKeyRing keyRing,
    http.Client? client,
    AppLogger? logger,
  }) : _config = config,
       _keyRing = keyRing,
       _client = client ?? http.Client(),
       _logger = logger;

  @override
  String get providerName => 'DaoStream Native Ads (Gateway)';

  bool get isConfigured =>
      _config.gatewayApiUrl != null && _config.gatewayApiUrl!.isNotEmpty;

  Uri? _endpoint(String path, [Map<String, String>? query]) {
    final rawBase = _config.gatewayApiUrl;
    if (rawBase == null || rawBase.isEmpty) return null;
    final cleanBase = rawBase.endsWith('/')
        ? rawBase.substring(0, rawBase.length - 1)
        : rawBase;
    return Uri.parse('$cleanBase$path').replace(queryParameters: query);
  }

  /// Constrói header `Authorization: Nostr <base64>` segundo NIP-98 (`kind: 27235`).
  Future<String?> buildNip98AuthHeader({
    required Uri uri,
    required String method,
    NostrSigner? signer,
  }) async {
    if (signer == null) return null;
    try {
      final event = await signer.signEvent(
        kind: nip98HttpAuthKind,
        content: '',
        tags: <List<String>>[
          ['u', uri.toString()],
          ['method', method.toUpperCase()],
        ],
        createdAt: DateTime.now().toUtc(),
      );
      final encoded = base64Encode(utf8.encode(jsonEncode(event.toMap())));
      return 'Nostr $encoded';
    } catch (e) {
      _logger?.warning(
        'GatewayService',
        'Falha ao assinar cabeçalho NIP-98; seguindo como sessão anônima.',
        error: e,
      );
      return null;
    }
  }

  /// Sincroniza plano/assinatura e chaves rotacionadas do catálogo cifrado.
  Future<GatewaySessionResult> syncSession({NostrSigner? signer}) async {
    final uri = _endpoint('/v1/session');
    if (uri == null) {
      return GatewaySessionResult(
        entitlement: UserEntitlement(
          tier: PlanTier.free,
          adsEnabled: _config.enableAds,
          source: 'local-default',
        ),
        activeCatalogKeyId: _keyRing.activeKeyId,
        loadedKeysCount: _keyRing.keyIds.length,
      );
    }

    final headers = <String, String>{
      'Accept': 'application/json',
      'X-DaoStream-Client': 'daostream-flutter',
    };
    final authHeader = await buildNip98AuthHeader(
      uri: uri,
      method: 'GET',
      signer: signer,
    );
    if (authHeader != null) {
      headers['Authorization'] = authHeader;
    }

    final response = await _client
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) {
      throw StateError('Gateway respondeu HTTP ${response.statusCode}.');
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Resposta inválida do Gateway /v1/session.');
    }

    final entitlement = UserEntitlement.fromJson(decoded);
    var loadedKeys = 0;
    final rawKeys = decoded['catalog_keys'];
    if (rawKeys is Map) {
      final stringMap = <String, String>{};
      for (final entry in rawKeys.entries) {
        if (entry.key is String && entry.value is String) {
          stringMap[entry.key as String] = entry.value as String;
        }
      }
      loadedKeys = _keyRing.upsertBase64Keys(
        stringMap,
        activeKeyId: decoded['active_kid'] as String?,
      );
    }

    return GatewaySessionResult(
      entitlement: entitlement,
      activeCatalogKeyId: _keyRing.activeKeyId,
      loadedKeysCount: loadedKeys,
    );
  }

  @override
  Future<List<NativeAdItem>> fetchAds({
    required AdPlacement placement,
    String? workSlug,
  }) async {
    if (!_config.enableAds) return const <NativeAdItem>[];
    final uri = _endpoint('/v1/ads', <String, String>{
      'placement': placement.wireName,
      if (workSlug != null && workSlug.trim().isNotEmpty)
        'work': workSlug.trim(),
    });
    if (uri == null) return const <NativeAdItem>[];

    try {
      final response = await _client
          .get(
            uri,
            headers: const <String, String>{
              'Accept': 'application/json',
              'X-DaoStream-Client': 'daostream-flutter',
            },
          )
          .timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) return const <NativeAdItem>[];
      final decoded = jsonDecode(response.body);
      final rawList = decoded is Map<String, dynamic>
          ? decoded['ads']
          : decoded;
      if (rawList is! List) return const <NativeAdItem>[];

      final parsed = <NativeAdItem>[];
      for (final item in rawList) {
        if (item is Map<String, dynamic>) {
          final ad = NativeAdItem.tryFromJson(item);
          if (ad != null) parsed.add(ad);
        }
      }
      return List<NativeAdItem>.unmodifiable(parsed);
    } catch (e) {
      _logger?.warning(
        'GatewayService',
        'Falha ao carregar anúncios nativos (${placement.wireName})',
        error: e,
      );
      return const <NativeAdItem>[];
    }
  }

  /// Solicita uma URL segura (`https://`) de checkout Pix/Cartão/Lightning
  /// vinculada ao `npub` do usuário para ativação automática via webhook.
  Future<String?> createCheckoutUrl({
    required PlanTier tier,
    required String pubKeyHex,
    NostrSigner? signer,
  }) async {
    final uri = _endpoint('/v1/checkout');
    if (uri == null) return null;

    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'X-DaoStream-Client': 'daostream-flutter',
    };
    final authHeader = await buildNip98AuthHeader(
      uri: uri,
      method: 'POST',
      signer: signer,
    );
    if (authHeader != null) {
      headers['Authorization'] = authHeader;
    }

    final response = await _client
        .post(
          uri,
          headers: headers,
          body: jsonEncode(<String, dynamic>{
            'tier': tier.id,
            'pubkey': pubKeyHex.trim().toLowerCase(),
          }),
        )
        .timeout(const Duration(seconds: 10));

    if (response.statusCode != 200) return null;
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) return null;
    return NostrUrlValidator.sanitizeHttpsUrl(
      decoded['checkout_url'] as String?,
    );
  }
}

final gatewaySessionServiceProvider = Provider<GatewaySessionService>((ref) {
  return GatewaySessionService(
    config: ref.watch(appConfigProvider),
    keyRing: ref.watch(catalogKeyRingProvider),
    logger: ref.read(appLoggerProvider),
  );
});

final adProvider = Provider<IAdProvider>(
  (ref) => ref.watch(gatewaySessionServiceProvider),
);

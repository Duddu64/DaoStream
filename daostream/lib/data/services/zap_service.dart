import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:http/http.dart' as http;

import '../../core/nostr/nostr_event_validator.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/services/nostr_signer.dart';

class LnurlPayMetadata {
  final String callbackUrl;
  final int minSendableMsat;
  final int maxSendableMsat;
  final bool allowsNostr;
  final String? nostrPubKey;

  const LnurlPayMetadata({
    required this.callbackUrl,
    required this.minSendableMsat,
    required this.maxSendableMsat,
    required this.allowsNostr,
    this.nostrPubKey,
  });

  bool get supportsNostrZaps =>
      allowsNostr && nostrPubKey != null && isValidHex64(nostrPubKey);
}

class ZapInvoiceResult {
  final String bolt11;
  final int amountSats;
  final NostrEvent zapRequestEvent;

  const ZapInvoiceResult({
    required this.bolt11,
    required this.amountSats,
    required this.zapRequestEvent,
  });
}

class VerifiedZapReceipt {
  final String receiptEventId;
  final String senderPubKey;
  final String recipientPubKey;
  final int amountSats;
  final String comment;
  final String bolt11;
  final DateTime createdAt;

  const VerifiedZapReceipt({
    required this.receiptEventId,
    required this.senderPubKey,
    required this.recipientPubKey,
    required this.amountSats,
    required this.comment,
    required this.bolt11,
    required this.createdAt,
  });
}

/// Serviço NIP-57 (Lightning Zaps):
/// - Descoberta LNURL-pay a partir de `lud16` com validação `https://`;
/// - Criação/assinatura de Zap Request (`kind: 9734`) via [NostrSigner];
/// - Solicitação de invoice BOLT-11;
/// - Verificação criptográfica de Zap Receipt (`kind: 9735`) conferindo
///   `nostrPubkey` do provedor LNURL + integridade do `kind: 9734` embutido.
class ZapService {
  final http.Client _httpClient;
  final NostrEventValidator _validator;
  final Duration _timeout;

  ZapService({
    http.Client? httpClient,
    NostrEventValidator? validator,
    Duration timeout = const Duration(seconds: 8),
  }) : _httpClient = httpClient ?? http.Client(),
       _validator = validator ?? NostrEventValidator(),
       _timeout = timeout;

  Future<LnurlPayMetadata> resolveLud16(String lud16) async {
    final parts = lud16.trim().toLowerCase().split('@');
    if (parts.length != 2 || parts[0].isEmpty || !parts[1].contains('.')) {
      throw const FormatException('Endereço Lightning (lud16) inválido.');
    }

    final urlStr =
        'https://${parts[1]}/.well-known/lnurlp/${Uri.encodeComponent(parts[0])}';
    final safeUrl = NostrUrlValidator.sanitizeHttpsUrl(urlStr);
    if (safeUrl == null) {
      throw const FormatException('Domínio LNURL-pay inválido ou inseguro.');
    }

    final response = await _httpClient
        .get(Uri.parse(safeUrl), headers: const {'Accept': 'application/json'})
        .timeout(_timeout);

    if (response.statusCode != 200) {
      throw StateError(
        'Servidor LNURL-pay respondeu HTTP ${response.statusCode}.',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Resposta LNURL-pay malformada.');
    }

    final callback = NostrUrlValidator.sanitizeHttpsUrl(
      decoded['callback'] as String?,
    );
    if (callback == null) {
      throw const FormatException('Callback LNURL-pay inválido ou inseguro.');
    }

    final nostrPubKey = (decoded['nostrPubkey'] as String?)?.toLowerCase();
    return LnurlPayMetadata(
      callbackUrl: callback,
      minSendableMsat: (decoded['minSendable'] as num?)?.toInt() ?? 1000,
      maxSendableMsat:
          (decoded['maxSendable'] as num?)?.toInt() ?? 100000000000,
      allowsNostr: decoded['allowsNostr'] == true,
      nostrPubKey: isValidHex64(nostrPubKey) ? nostrPubKey : null,
    );
  }

  Future<ZapInvoiceResult> requestZapInvoice({
    required String recipientPubKey,
    required String lud16,
    required int amountSats,
    required NostrSigner signer,
    required List<String> relays,
    String? targetEventId,
    AddressableCoordinate? targetAddress,
    String comment = '',
  }) async {
    if (amountSats <= 0) {
      throw ArgumentError.value(amountSats, 'amountSats', 'Valor deve ser > 0.');
    }
    if (!isValidHex64(recipientPubKey)) {
      throw const FormatException('Pubkey do destinatário inválida.');
    }

    final metadata = await resolveLud16(lud16);
    if (!metadata.supportsNostrZaps) {
      throw StateError(
        'O endereço $lud16 não suporta Zaps NOSTR (NIP-57).',
      );
    }

    final amountMsat = amountSats * 1000;
    if (amountMsat < metadata.minSendableMsat ||
        amountMsat > metadata.maxSendableMsat) {
      throw RangeError(
        'Valor fora dos limites aceitos pelo servidor LNURL ($amountMsat msat).',
      );
    }

    final safeRelays = relays
        .map((r) => r.trim())
        .where((r) => r.startsWith('wss://'))
        .toSet()
        .toList(growable: false);

    final tags = <List<String>>[
      ['relays', ...safeRelays],
      ['amount', '$amountMsat'],
      ['p', recipientPubKey.toLowerCase()],
      if (targetEventId != null && isValidHex64(targetEventId))
        ['e', targetEventId.toLowerCase()],
      if (targetAddress != null) ['a', targetAddress.toTagValue()],
    ];

    final zapRequest = await signer.signEvent(
      kind: NostrKinds.zapRequest,
      content: comment.trim(),
      tags: tags,
    );

    final callbackUri = Uri.parse(metadata.callbackUrl);
    final queryParams = Map<String, String>.of(callbackUri.queryParameters)
      ..['amount'] = '$amountMsat'
      ..['nostr'] = jsonEncode(zapRequest.toMap());

    final invoiceUri = callbackUri.replace(queryParameters: queryParams);
    final response = await _httpClient
        .get(invoiceUri, headers: const {'Accept': 'application/json'})
        .timeout(_timeout);

    if (response.statusCode != 200) {
      throw StateError(
        'Falha ao gerar invoice Lightning (HTTP ${response.statusCode}).',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> || decoded['pr'] is! String) {
      throw const FormatException('Invoice BOLT-11 ausente na resposta LNURL.');
    }

    final bolt11 = (decoded['pr'] as String).trim();
    if (!bolt11.toLowerCase().startsWith('ln')) {
      throw const FormatException('Invoice BOLT-11 com formato inválido.');
    }

    return ZapInvoiceResult(
      bolt11: bolt11,
      amountSats: amountSats,
      zapRequestEvent: zapRequest,
    );
  }

  /// Valida criptograficamente um recibo NIP-57 (`kind: 9735`).
  ///
  /// Rejeita recibos forjados conferindo:
  /// 1. Assinatura SHA-256 + Schnorr do recibo `9735`;
  /// 2. `receiptEvent.pubkey == expectedLnurlNostrPubKey`;
  /// 3. Assinatura SHA-256 + Schnorr do Zap Request (`9734`) embutido em `description`.
  VerifiedZapReceipt? verifyZapReceipt({
    required NostrEvent receiptEvent,
    required String expectedLnurlNostrPubKey,
  }) {
    if (receiptEvent.kind != NostrKinds.zapReceipt) return null;
    if (!_validator.isValid(receiptEvent)) return null;
    if (receiptEvent.pubkey.toLowerCase() !=
        expectedLnurlNostrPubKey.trim().toLowerCase()) {
      return null;
    }

    String? bolt11;
    String? descriptionRaw;
    String? recipientPubKey;

    for (final tag in receiptEvent.tags ?? const <List<String>>[]) {
      if (tag.length < 2) continue;
      switch (tag[0]) {
        case 'bolt11':
          bolt11 = tag[1].trim();
          break;
        case 'description':
          descriptionRaw = tag[1];
          break;
        case 'p':
          if (isValidHex64(tag[1])) recipientPubKey = tag[1].toLowerCase();
          break;
      }
    }

    if (bolt11 == null ||
        !bolt11.toLowerCase().startsWith('ln') ||
        descriptionRaw == null ||
        recipientPubKey == null) {
      return null;
    }

    Map<String, dynamic> reqJson;
    try {
      final decoded = jsonDecode(descriptionRaw);
      if (decoded is! Map<String, dynamic>) return null;
      reqJson = decoded;
    } catch (_) {
      return null;
    }

    final reqCreatedSec = (reqJson['created_at'] as num?)?.toInt();
    final reqTags = reqJson['tags'];
    if (reqJson['id'] is! String ||
        reqJson['kind'] != NostrKinds.zapRequest ||
        reqJson['pubkey'] is! String ||
        reqJson['sig'] is! String ||
        reqCreatedSec == null ||
        reqTags is! List) {
      return null;
    }

    final zapRequest = NostrEvent(
      id: reqJson['id'] as String,
      kind: NostrKinds.zapRequest,
      pubkey: reqJson['pubkey'] as String,
      content: reqJson['content'] is String ? reqJson['content'] as String : '',
      sig: reqJson['sig'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        reqCreatedSec * 1000,
        isUtc: true,
      ),
      tags: reqTags
          .whereType<List>()
          .map((t) => t.map((e) => e.toString()).toList(growable: false))
          .toList(growable: false),
    );

    if (!_validator.isValid(zapRequest)) return null;

    var amountMsat = 0;
    for (final tag in zapRequest.tags ?? const <List<String>>[]) {
      if (tag.length >= 2 && tag[0] == 'amount') {
        amountMsat = int.tryParse(tag[1]) ?? 0;
        break;
      }
    }
    if (amountMsat <= 0) return null;

    return VerifiedZapReceipt(
      receiptEventId: receiptEvent.id!.toLowerCase(),
      senderPubKey: zapRequest.pubkey.toLowerCase(),
      recipientPubKey: recipientPubKey,
      amountSats: amountMsat ~/ 1000,
      comment: zapRequest.content ?? '',
      bolt11: bolt11,
      createdAt: receiptEvent.createdAt!.toUtc(),
    );
  }
}

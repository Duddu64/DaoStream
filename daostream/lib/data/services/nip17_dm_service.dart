import 'dart:convert';
import 'dart:math';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nip44_crypto.dart';
import '../../core/nostr/nostr_event_validator.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/direct_message.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/nostr_data_source.dart';

/// Serviço de Mensagens Diretas Privadas segundo **NIP-17 + NIP-59 (Gift Wrap)**
/// sobre criptografia **NIP-44 v2**.
///
/// Proteções de metadados e segurança aplicadas:
/// - Envelope de 3 camadas: Rumor (`14`, sem assinatura) -> Seal (`13`, assinado pelo autor) -> Gift Wrap (`1059`, assinado por chave efêmera aleatória);
/// - Timestamps ofuscados aleatoriamente em até 48h no passado no Seal e no Gift Wrap;
/// - Validação anti-impersonation rigorosa: rejeita se `rumor.pubkey != seal.pubkey`.
class Nip17DmService {
  static const int _maxTimestampJitterSeconds = 2 * 24 * 60 * 60; // 48h

  final INostrDataSource _nostrDataSource;
  final NostrEventValidator _validator;
  final Random _random;
  final DateTime Function() _now;

  Nip17DmService({
    required INostrDataSource nostrDataSource,
    NostrEventValidator? validator,
    Random? random,
    DateTime Function()? now,
  }) : _nostrDataSource = nostrDataSource,
       _validator = validator ?? NostrEventValidator(),
       _random = random ?? Random.secure(),
       _now = now ?? DateTime.now;

  /// Constrói um Gift Wrap (`kind: 1059`) pronto para envio ao destinatário.
  Future<NostrEvent> createGiftWrap({
    required String recipientPubKey,
    required String content,
    required NostrSigner senderSigner,
    String? subject,
    String? wrapTargetPubKey,
  }) async {
    final recipient = recipientPubKey.trim().toLowerCase();
    final targetForEnvelope = (wrapTargetPubKey ?? recipient)
        .trim()
        .toLowerCase();
    final trimmedContent = content.trim();

    if (!isValidHex64(recipient) || !isValidHex64(targetForEnvelope)) {
      throw const FormatException('Pubkey de destinatário inválida para NIP-17.');
    }
    if (trimmedContent.isEmpty) {
      throw ArgumentError.value(content, 'content', 'Mensagem vazia.');
    }

    final senderPubKey = (await senderSigner.getPublicKey()).toLowerCase();
    final rumorCreatedAt = _now().toUtc();
    final rumorTags = <List<String>>[
      ['p', recipient],
      if (subject != null && subject.trim().isNotEmpty)
        ['subject', subject.trim()],
    ];

    final rumorId = NostrEvent.getEventId(
      kind: NostrKinds.directMessage,
      content: trimmedContent,
      createdAt: rumorCreatedAt,
      tags: rumorTags,
      pubkey: senderPubKey,
    );

    // Camada 1: Rumor (`kind: 14`, intencionalmente sem `sig` para plausibilidade negável).
    final rumorMap = <String, dynamic>{
      'id': rumorId,
      'pubkey': senderPubKey,
      'created_at': rumorCreatedAt.millisecondsSinceEpoch ~/ 1000,
      'kind': NostrKinds.directMessage,
      'tags': rumorTags,
      'content': trimmedContent,
    };

    // Camada 2: Seal (`kind: 13`, cifrado para `targetForEnvelope`, `tags: []`).
    final sealedContent = await senderSigner.nip44Encrypt(
      targetForEnvelope,
      jsonEncode(rumorMap),
    );
    final sealEvent = await senderSigner.signEvent(
      kind: NostrKinds.seal,
      content: sealedContent,
      tags: const [],
      createdAt: _obfuscatedTimestamp(),
    );

    // Camada 3: Gift Wrap (`kind: 1059`, assinado por par efêmero descartável).
    final ephemeralKeys = NostrKeyPairs.generate();
    final wrapConvKey = Nip44Crypto.getConversationKey(
      privateKeyHex: ephemeralKeys.private,
      peerPubKeyHex: targetForEnvelope,
    );
    final wrappedContent = Nip44Crypto.encrypt(
      plaintext: jsonEncode(sealEvent.toMap()),
      conversationKey: wrapConvKey,
    );

    return NostrEvent.fromPartialData(
      kind: NostrKinds.giftWrap,
      content: wrappedContent,
      keyPairs: ephemeralKeys,
      createdAt: _obfuscatedTimestamp(),
      tags: [
        ['p', targetForEnvelope],
      ],
    );
  }

  /// Envia DM NIP-17 publicando o Gift Wrap do destinatário e (opcionalmente)
  /// uma cópia cifrada para o próprio remetente sincronizar histórico.
  Future<DirectMessageEntity> sendDirectMessage({
    required String recipientPubKey,
    required String content,
    required NostrSigner senderSigner,
    String? subject,
    bool sendSelfCopy = true,
  }) async {
    final senderPubKey = (await senderSigner.getPublicKey()).toLowerCase();
    final recipient = recipientPubKey.trim().toLowerCase();

    final recipientWrap = await createGiftWrap(
      recipientPubKey: recipient,
      content: content,
      senderSigner: senderSigner,
      subject: subject,
      wrapTargetPubKey: recipient,
    );
    await _nostrDataSource.publishSignedEvent(recipientWrap);

    if (sendSelfCopy && senderPubKey != recipient) {
      final selfWrap = await createGiftWrap(
        recipientPubKey: recipient,
        content: content,
        senderSigner: senderSigner,
        subject: subject,
        wrapTargetPubKey: senderPubKey,
      );
      await _nostrDataSource.publishSignedEvent(selfWrap);
    }

    return DirectMessageEntity(
      id: recipientWrap.id ?? '',
      senderPubKey: senderPubKey,
      recipientPubKey: recipient,
      content: content.trim(),
      subject: subject?.trim().isEmpty == true ? null : subject?.trim(),
      createdAt: _now().toUtc(),
    );
  }

  /// Desembrulha e verifica criptograficamente um Gift Wrap (`kind: 1059`).
  /// Retorna `null` se qualquer camada for inválida ou houver tentativa de spoofing.
  Future<DirectMessageEntity?> unwrapGiftWrap({
    required NostrEvent giftWrap,
    required NostrSigner recipientSigner,
  }) async {
    if (giftWrap.kind != NostrKinds.giftWrap) return null;
    if (!_validator.isValid(giftWrap)) return null;
    if (giftWrap.content == null || giftWrap.content!.isEmpty) return null;

    // 1. Decifra Gift Wrap -> Seal (`kind: 13`)
    Map<String, dynamic> sealJson;
    try {
      final sealRaw = await recipientSigner.nip44Decrypt(
        giftWrap.pubkey,
        giftWrap.content!,
      );
      final decoded = jsonDecode(sealRaw);
      if (decoded is! Map<String, dynamic>) return null;
      sealJson = decoded;
    } catch (_) {
      return null;
    }

    final sealEvent = _parseSignedEvent(sealJson);
    if (sealEvent == null ||
        sealEvent.kind != NostrKinds.seal ||
        !_validator.isValid(sealEvent) ||
        sealEvent.content == null) {
      return null;
    }

    // 2. Decifra Seal -> Rumor (`kind: 14`)
    Map<String, dynamic> rumorJson;
    try {
      final rumorRaw = await recipientSigner.nip44Decrypt(
        sealEvent.pubkey,
        sealEvent.content!,
      );
      final decoded = jsonDecode(rumorRaw);
      if (decoded is! Map<String, dynamic>) return null;
      rumorJson = decoded;
    } catch (_) {
      return null;
    }

    if (rumorJson['kind'] != NostrKinds.directMessage) return null;
    final rumorPubKey = (rumorJson['pubkey'] as String?)?.toLowerCase();
    final sealPubKey = sealEvent.pubkey.toLowerCase();

    // Regra crítica NIP-17: impede que um Seal forje um Rumor com pubkey de terceiro.
    if (rumorPubKey == null || rumorPubKey != sealPubKey) return null;

    final content = rumorJson['content'];
    final createdSec = (rumorJson['created_at'] as num?)?.toInt();
    final rawTags = rumorJson['tags'];
    if (content is! String || createdSec == null || rawTags is! List) {
      return null;
    }

    String? recipientPubKey;
    String? subject;
    for (final rawTag in rawTags.whereType<List>()) {
      if (rawTag.length < 2) continue;
      final key = rawTag[0].toString();
      final val = rawTag[1].toString().trim();
      if (key == 'p' && recipientPubKey == null && isValidHex64(val)) {
        recipientPubKey = val.toLowerCase();
      } else if (key == 'subject' && val.isNotEmpty) {
        subject = val;
      }
    }

    if (recipientPubKey == null) return null;
    final rumorId = (rumorJson['id'] as String?) ?? giftWrap.id!;

    return DirectMessageEntity(
      id: rumorId.toLowerCase(),
      senderPubKey: rumorPubKey,
      recipientPubKey: recipientPubKey,
      content: content,
      subject: subject,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        createdSec * 1000,
        isUtc: true,
      ),
    );
  }

  /// Assina o stream de Gift Wraps (`kind: 1059`) endereçados ao usuário ativo.
  Stream<DirectMessageEntity> listenIncomingMessages(
    NostrSigner recipientSigner,
  ) async* {
    final myPubKey = (await recipientSigner.getPublicKey()).toLowerCase();
    await _nostrDataSource.initRelays();

    final seenIds = <String>{};
    await for (final wrap in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.giftWrap],
        p: [myPubKey],
        limit: 100,
      ),
    ])) {
      final dm = await unwrapGiftWrap(
        giftWrap: wrap,
        recipientSigner: recipientSigner,
      );
      if (dm == null) continue;
      if (!seenIds.add(dm.id)) continue;
      yield dm;
    }
  }

  DateTime _obfuscatedTimestamp() {
    final jitterSec = _random.nextInt(_maxTimestampJitterSeconds);
    return _now().toUtc().subtract(Duration(seconds: jitterSec));
  }

  NostrEvent? _parseSignedEvent(Map<String, dynamic> map) {
    final createdSec = (map['created_at'] as num?)?.toInt();
    final rawTags = map['tags'];
    if (map['id'] is! String ||
        map['kind'] is! int ||
        map['pubkey'] is! String ||
        map['sig'] is! String ||
        createdSec == null ||
        rawTags is! List) {
      return null;
    }

    return NostrEvent(
      id: map['id'] as String,
      kind: map['kind'] as int,
      pubkey: map['pubkey'] as String,
      content: map['content'] is String ? map['content'] as String : '',
      sig: map['sig'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        createdSec * 1000,
        isUtc: true,
      ),
      tags: rawTags
          .whereType<List>()
          .map((t) => t.map((e) => e.toString()).toList(growable: false))
          .toList(growable: false),
    );
  }
}

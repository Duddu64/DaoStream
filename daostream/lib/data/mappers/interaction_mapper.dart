import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_event_validator.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/interaction.dart';

/// Mapper NIP-25 (`kind: 7` Reactions), NIP-18 (`kind: 6`/`16` Reposts)
/// e NIP-57 (`kind: 9735` Zap Receipts).
class InteractionMapper {
  final NostrEventValidator _validator;

  InteractionMapper({NostrEventValidator? validator})
    : _validator = validator ?? NostrEventValidator();

  InteractionEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    final kind = event.kind;
    if (id == null ||
        createdAt == null ||
        kind == null ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    if (kind == NostrKinds.zapReceipt) {
      return _tryParseZapReceipt(event, id, createdAt);
    }

    InteractionType? type;
    if (kind == NostrKinds.reaction) {
      // NIP-25: '-' representa downvote/dislike; demais valores ('+', emoji) contam como reação positiva.
      if ((event.content ?? '').trim() == '-') return null;
      type = InteractionType.like;
    } else if (kind == NostrKinds.repost || kind == NostrKinds.genericRepost) {
      type = InteractionType.repost;
    } else {
      return null;
    }

    String? targetEventId;
    AddressableCoordinate? targetCoord;
    int? targetKind;

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2) continue;
      final key = tag[0];
      final value = tag[1].trim();
      if (key == 'e' && isValidHex64(value)) {
        // NIP-25: o último `e` tag aponta para o evento reagido.
        targetEventId = value.toLowerCase();
      } else if (key == 'a') {
        final parsed = AddressableCoordinate.tryParse(value);
        if (parsed != null) targetCoord = parsed;
      } else if (key == 'k') {
        targetKind = int.tryParse(value);
      }
    }

    if (targetEventId == null && targetCoord == null) return null;

    return InteractionEntity(
      eventId: id.toLowerCase(),
      targetEventId: targetEventId,
      targetCoordinate: targetCoord,
      targetKind: targetKind,
      senderPubKey: event.pubkey.toLowerCase(),
      type: type,
      content: (event.content ?? '+').trim().isEmpty
          ? '+'
          : (event.content ?? '+').trim(),
      createdAt: createdAt.toUtc(),
    );
  }

  InteractionEntity? _tryParseZapReceipt(
    NostrEvent event,
    String id,
    DateTime createdAt,
  ) {
    String? targetEventId;
    AddressableCoordinate? targetCoord;
    String? descriptionRaw;

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length < 2) continue;
      final key = tag[0];
      final value = tag[1].trim();
      if (key == 'e' && isValidHex64(value)) {
        targetEventId = value.toLowerCase();
      } else if (key == 'a') {
        final parsed = AddressableCoordinate.tryParse(value);
        if (parsed != null) targetCoord = parsed;
      } else if (key == 'description') {
        descriptionRaw = tag[1];
      }
    }

    if (descriptionRaw == null || descriptionRaw.isEmpty) return null;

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
      if (tag.length < 2) continue;
      if (tag[0] == 'amount') {
        amountMsat = int.tryParse(tag[1]) ?? 0;
      } else if (tag[0] == 'e' && targetEventId == null && isValidHex64(tag[1])) {
        targetEventId = tag[1].toLowerCase();
      } else if (tag[0] == 'a' && targetCoord == null) {
        final parsed = AddressableCoordinate.tryParse(tag[1]);
        if (parsed != null) targetCoord = parsed;
      }
    }

    if (amountMsat <= 0 || (targetEventId == null && targetCoord == null)) {
      return null;
    }

    return InteractionEntity(
      eventId: id.toLowerCase(),
      targetEventId: targetEventId,
      targetCoordinate: targetCoord,
      senderPubKey: zapRequest.pubkey.toLowerCase(),
      type: InteractionType.zap,
      content: zapRequest.content ?? '',
      zapAmountSats: amountMsat ~/ 1000,
      createdAt: createdAt.toUtc(),
    );
  }

  List<List<String>> buildReactionTags({
    String? targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int? targetKind,
    String? relayHint,
  }) {
    return <List<String>>[
      if (targetEventId != null && isValidHex64(targetEventId))
        ['e', targetEventId.toLowerCase(), ?relayHint],
      if (targetCoordinate != null)
        ['a', targetCoordinate.toTagValue(), ?relayHint],
      ['p', targetPubKey.toLowerCase(), ?relayHint],
      if (targetKind != null) ['k', '$targetKind'],
    ];
  }

  List<List<String>> buildRepostTags({
    required String targetEventId,
    required String targetPubKey,
    AddressableCoordinate? targetCoordinate,
    int targetKind = NostrKinds.shortTextNote,
    String? relayHint,
  }) {
    return <List<String>>[
      ['e', targetEventId.toLowerCase(), relayHint ?? ''],
      if (targetCoordinate != null)
        ['a', targetCoordinate.toTagValue(), relayHint ?? ''],
      ['p', targetPubKey.toLowerCase()],
      if (targetKind != NostrKinds.shortTextNote) ['k', '$targetKind'],
    ];
  }
}

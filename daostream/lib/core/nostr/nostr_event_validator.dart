import 'package:dart_nostr/dart_nostr.dart';

import 'nostr_parsers.dart';

enum EventRejectionReason {
  missingRequiredFields,
  invalidHexFormat,
  contentTooLarge,
  tooManyTags,
  timestampTooFarInFuture,
  idHashMismatch,
  invalidSignature,
}

class EventValidationResult {
  final bool isValid;
  final EventRejectionReason? reason;

  const EventValidationResult.valid() : isValid = true, reason = null;
  const EventValidationResult.invalid(this.reason) : isValid = false;
}

/// Validador criptográfico e estrutural de eventos NOSTR recebidos de relays.
///
/// Fecha duas brechas críticas:
/// 1. Recalcula o SHA-256 canônico (NIP-01) antes de chamar `event.isVerified()`,
///    pois `dart_nostr` verifica apenas `sig` contra `id` sem recomputar `id`.
/// 2. Rejeita payloads abusivos e eventos com `created_at` no futuro (anti-pinning).
class NostrEventValidator {
  final int maxContentLength;
  final int maxTagCount;
  final Duration maxFutureDrift;
  final DateTime Function() _now;

  NostrEventValidator({
    this.maxContentLength = 100000,
    this.maxTagCount = 500,
    this.maxFutureDrift = const Duration(minutes: 15),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  bool isValid(NostrEvent event) => validate(event).isValid;

  EventValidationResult validate(NostrEvent event) {
    final id = event.id;
    final kind = event.kind;
    final content = event.content;
    final sig = event.sig;
    final createdAt = event.createdAt;
    final tags = event.tags;

    if (id == null ||
        kind == null ||
        content == null ||
        sig == null ||
        createdAt == null ||
        tags == null) {
      return const EventValidationResult.invalid(
        EventRejectionReason.missingRequiredFields,
      );
    }

    if (!isValidHex64(id) ||
        !isValidHex64(event.pubkey) ||
        !isValidHex128(sig)) {
      return const EventValidationResult.invalid(
        EventRejectionReason.invalidHexFormat,
      );
    }

    if (content.length > maxContentLength) {
      return const EventValidationResult.invalid(
        EventRejectionReason.contentTooLarge,
      );
    }

    if (tags.length > maxTagCount) {
      return const EventValidationResult.invalid(
        EventRejectionReason.tooManyTags,
      );
    }

    final maxAllowedTimestamp = _now().toUtc().add(maxFutureDrift);
    if (createdAt.toUtc().isAfter(maxAllowedTimestamp)) {
      return const EventValidationResult.invalid(
        EventRejectionReason.timestampTooFarInFuture,
      );
    }

    final recomputedId = NostrEvent.getEventId(
      kind: kind,
      content: content,
      createdAt: createdAt,
      tags: tags,
      pubkey: event.pubkey,
    );

    if (recomputedId.toLowerCase() != id.toLowerCase()) {
      return const EventValidationResult.invalid(
        EventRejectionReason.idHashMismatch,
      );
    }

    try {
      if (!event.isVerified()) {
        return const EventValidationResult.invalid(
          EventRejectionReason.invalidSignature,
        );
      }
    } catch (_) {
      return const EventValidationResult.invalid(
        EventRejectionReason.invalidSignature,
      );
    }

    return const EventValidationResult.valid();
  }
}

import 'package:daostream/core/nostr/nostr_event_validator.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NostrEventValidator', () {
    late NostrKeyPairs keyPair;
    late DateTime fixedNow;
    late NostrEventValidator validator;

    setUp(() {
      keyPair = NostrKeyPairs.generate();
      fixedNow = DateTime.utc(2026, 12, 1, 12, 0, 0);
      validator = NostrEventValidator(now: () => fixedNow);
    });

    test('accepts a validly signed event', () {
      final event = NostrEvent.fromPartialData(
        kind: 1,
        content: 'Novo capítulo de manhwa!',
        keyPairs: keyPair,
        tags: const [
          ['t', 'manhua'],
        ],
        createdAt: fixedNow,
      );

      final result = validator.validate(event);
      expect(result.isValid, isTrue);
      expect(result.reason, isNull);
    });

    test('rejects tampered content even when sig matches original id', () {
      final original = NostrEvent.fromPartialData(
        kind: 1,
        content: 'Mensagem legítima',
        keyPairs: keyPair,
        tags: const [
          ['t', 'manhua'],
        ],
        createdAt: fixedNow,
      );

      final forged = NostrEvent(
        id: original.id,
        kind: original.kind,
        content: 'CONTEÚDO ADULTERADO POR RELAY MALICIOSO',
        sig: original.sig,
        pubkey: original.pubkey,
        createdAt: original.createdAt,
        tags: original.tags,
      );

      final result = validator.validate(forged);
      expect(result.isValid, isFalse);
      expect(result.reason, EventRejectionReason.idHashMismatch);
    });

    test('rejects event with invalid Schnorr signature', () {
      final original = NostrEvent.fromPartialData(
        kind: 1,
        content: 'Teste assinatura',
        keyPairs: keyPair,
        createdAt: fixedNow,
      );

      final badSig = '0' * 128;
      final tampered = NostrEvent(
        id: original.id,
        kind: original.kind,
        content: original.content,
        sig: badSig,
        pubkey: original.pubkey,
        createdAt: original.createdAt,
        tags: original.tags,
      );

      final result = validator.validate(tampered);
      expect(result.isValid, isFalse);
      expect(result.reason, EventRejectionReason.invalidSignature);
    });

    test('rejects future-dated events beyond maxFutureDrift', () {
      final futureEvent = NostrEvent.fromPartialData(
        kind: 1,
        content: 'Spam pinado no topo',
        keyPairs: keyPair,
        createdAt: fixedNow.add(const Duration(hours: 2)),
      );

      final result = validator.validate(futureEvent);
      expect(result.isValid, isFalse);
      expect(result.reason, EventRejectionReason.timestampTooFarInFuture);
    });

    test('rejects oversized payload content', () {
      final strictValidator = NostrEventValidator(
        maxContentLength: 20,
        now: () => fixedNow,
      );

      final largeEvent = NostrEvent.fromPartialData(
        kind: 1,
        content: 'A' * 25,
        keyPairs: keyPair,
        createdAt: fixedNow,
      );

      final result = strictValidator.validate(largeEvent);
      expect(result.isValid, isFalse);
      expect(result.reason, EventRejectionReason.contentTooLarge);
    });
  });
}

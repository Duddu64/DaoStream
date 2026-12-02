import 'dart:io';

import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/nostr/nostr_event_validator.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/observability/app_logger.dart';
import 'package:daostream/core/observability/relay_telemetry.dart';
import 'package:daostream/core/performance/image_memory_tuning.dart';
import 'package:daostream/data/datasources/cache_persistence_io.dart';
import 'package:daostream/data/datasources/persistent_local_event_store.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppConfig', () {
    test('parses environments, filters insecure URLs, and clamps limits', () {
      final config = AppConfig.fromValues(
        envName: 'prod',
        relaysCsv: 'wss://relay.daostream.app, ws://insecure.local, wss://nos.lol',
        blossomCsv: 'https://blossom.daostream.app, http://bad.example.com',
        maxImageCacheMb: 999,
        maxDecodedWidthPx: 100,
      );

      expect(config.environment, AppEnvironment.prod);
      expect(config.enableVerboseLogs, isFalse);
      expect(
        config.bootstrapRelays,
        ['wss://relay.daostream.app', 'wss://nos.lol'],
      );
      expect(config.blossomServers, ['https://blossom.daostream.app']);
      expect(config.maxImageCacheBytes, 256 * 1024 * 1024);
      expect(config.maxDecodedImageWidthPx, 480);
    });
  });

  group('RelayTelemetry & AppLogger', () {
    test('tracks relay status, subscriptions, accepted/rejected events, and streams updates', () async {
      final telemetry = RelayTelemetry();
      final snapshots = <RelayTelemetrySnapshot>[];
      final sub = telemetry.stream.listen(snapshots.add);

      telemetry.registerRelays(const ['wss://relay.damus.io', 'wss://nos.lol']);
      telemetry.recordRelayConnected('wss://relay.damus.io');
      telemetry.recordRelayError('wss://nos.lol', 'timeout');
      telemetry.recordSubscriptionOpened();
      telemetry.recordEventAccepted();
      telemetry.recordEventDuplicate();
      telemetry.recordEventRejected(EventRejectionReason.idHashMismatch);
      telemetry.recordSubscriptionClosed();

      await Future<void>.delayed(Duration.zero);

      final snap = telemetry.snapshot;
      expect(snap.connectedRelayCount, 1);
      expect(snap.relays['wss://relay.damus.io']?.status, RelayStatus.connected);
      expect(snap.relays['wss://nos.lol']?.status, RelayStatus.error);
      expect(snap.relays['wss://nos.lol']?.errorCount, 1);
      expect(snap.activeSubscriptions, 0);
      expect(snap.totalEventsAccepted, 1);
      expect(snap.totalEventsDuplicate, 1);
      expect(snap.totalEventsRejected, 1);
      expect(
        snap.rejectedByReason[EventRejectionReason.idHashMismatch],
        1,
      );
      expect(snapshots, isNotEmpty);

      await sub.cancel();
      telemetry.dispose();
    });

    test('AppLogger keeps bounded ring buffer', () {
      final logger = AppLogger(maxEntries: 3, verbose: true);
      logger.debug('Test', '1');
      logger.info('Test', '2');
      logger.warning('Test', '3');
      logger.error('Test', '4');

      expect(logger.recentEntries.length, 3);
      expect(logger.recentEntries.first.message, '2');
      expect(logger.recentEntries.last.message, '4');
    });
  });

  group('FileCachePersistence & PersistentLocalEventStore', () {
    test('atomically persists snapshot to disk and hydrates a fresh store', () async {
      final tempDir = await Directory.systemTemp.createTemp('daostream_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final persistence = FileCachePersistence(directory: tempDir);
      final store1 = PersistentLocalEventStore(
        persistence: persistence,
        flushDebounce: const Duration(milliseconds: 20),
      );

      final keyPair = NostrKeyPairs.generate();
      final workEvent = NostrEvent.fromPartialData(
        kind: NostrKinds.daoStreamWork,
        content: 'Sinopse persistida',
        keyPairs: keyPair,
        tags: const [
          ['d', 'tower-of-god'],
          ['title', 'Tower of God'],
          ['work-type', 'manhwa'],
        ],
      );

      expect(store1.upsertEvent(workEvent), isTrue);
      expect(store1.hasPendingFlush, isTrue);

      await store1.flushNow();
      expect(store1.hasPendingFlush, isFalse);
      expect(await store1.persistedSizeBytes(), greaterThan(0));
      store1.dispose();

      // Novo store hidrata o catálogo do disco
      final store2 = PersistentLocalEventStore(persistence: persistence);
      final hydratedCount = await store2.hydrate();
      expect(hydratedCount, 1);

      final coord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: keyPair.public.toLowerCase(),
        identifier: 'tower-of-god',
      );
      expect(store2.getWork(coord)?.title, 'Tower of God');

      await store2.clearAll();
      expect(await store2.persistedSizeBytes(), 0);
      store2.dispose();
    });
  });

  group('ImageMemoryTuning', () {
    test('clamps target decode width within safe bounds', () {
      expect(
        ImageMemoryTuning.computeTargetWidthPx(
          logicalWidth: 390,
          devicePixelRatio: 3.0,
          maxWidthPx: 1440,
        ),
        1170,
      );
      expect(
        ImageMemoryTuning.computeTargetWidthPx(
          logicalWidth: 2000,
          devicePixelRatio: 2.0,
          maxWidthPx: 1440,
        ),
        1440,
      );
      expect(
        ImageMemoryTuning.computeTargetWidthPx(
          logicalWidth: 100,
          devicePixelRatio: 1.0,
          minWidthPx: 360,
        ),
        360,
      );
    });
  });
}

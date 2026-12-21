import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/observability/app_logger.dart';
import 'cache_persistence.dart';
import 'local_event_store.dart';
import 'local_event_store_factory_stub.dart'
    if (dart.library.io) 'local_event_store_factory_io.dart' as impl;

/// Cria o motor padrão de [IManagedLocalEventStore] para a plataforma atual:
/// - **Nativo (Android/iOS/Windows/macOS/Linux)**: [SqliteFtsLocalEventStore]
///   (SQLite3 + FTS5 + WAL) com migração automática de snapshots JSON legados
///   e fallback seguro para [PersistentLocalEventStore];
/// - **Web**: [PersistentLocalEventStore].
IManagedLocalEventStore createDefaultLocalEventStore({
  required ICachePersistence legacyJsonPersistence,
  Duration flushDebounce = const Duration(seconds: 2),
  String dbFileName = 'daostream_events_v1.sqlite',
  AppLogger? logger,
  CatalogKeyRing? keyRing,
}) => impl.createPlatformLocalEventStore(
  legacyJsonPersistence: legacyJsonPersistence,
  flushDebounce: flushDebounce,
  dbFileName: dbFileName,
  logger: logger,
  keyRing: keyRing,
);

import 'dart:io';

import '../../core/observability/app_logger.dart';
import 'cache_persistence.dart';
import 'cache_persistence_io.dart';
import 'local_event_store.dart';
import 'persistent_local_event_store.dart';
import 'sqlite_local_event_store.dart';

IManagedLocalEventStore createPlatformLocalEventStore({
  required ICachePersistence legacyJsonPersistence,
  Duration flushDebounce = const Duration(seconds: 2),
  String dbFileName = 'daostream_events_v1.sqlite',
  AppLogger? logger,
}) {
  try {
    if (legacyJsonPersistence is FileCachePersistence) {
      final dbDir = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}daostream_cache',
      );
      final dbPath = '${dbDir.path}${Platform.pathSeparator}$dbFileName';
      return SqliteFtsLocalEventStore.file(
        dbPath,
        legacyJsonPersistence: legacyJsonPersistence,
        logger: logger,
      );
    }

    // Em ambientes de teste com MemoryCachePersistence, usa SQLite FTS5 em memória
    // para manter isolamento total sem gravar arquivos no disco.
    return SqliteFtsLocalEventStore.inMemory(
      legacyJsonPersistence: legacyJsonPersistence,
      logger: logger,
    );
  } catch (error) {
    logger?.warning(
      'LocalStoreFactory',
      'Biblioteca nativa sqlite3 indisponível neste ambiente; usando fallback JSON.',
      error: error,
    );
    return PersistentLocalEventStore(
      persistence: legacyJsonPersistence,
      flushDebounce: flushDebounce,
      logger: logger,
    );
  }
}

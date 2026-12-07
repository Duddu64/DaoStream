import '../../core/observability/app_logger.dart';
import 'cache_persistence.dart';
import 'local_event_store.dart';
import 'persistent_local_event_store.dart';

IManagedLocalEventStore createPlatformLocalEventStore({
  required ICachePersistence legacyJsonPersistence,
  Duration flushDebounce = const Duration(seconds: 2),
  String dbFileName = 'daostream_events_v1.sqlite',
  AppLogger? logger,
}) {
  return PersistentLocalEventStore(
    persistence: legacyJsonPersistence,
    flushDebounce: flushDebounce,
    logger: logger,
  );
}

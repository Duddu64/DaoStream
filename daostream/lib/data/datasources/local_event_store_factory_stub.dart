import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/observability/app_logger.dart';
import '../mappers/chapter_mapper.dart';
import '../mappers/work_mapper.dart';
import 'cache_persistence.dart';
import 'local_event_store.dart';
import 'persistent_local_event_store.dart';

IManagedLocalEventStore createPlatformLocalEventStore({
  required ICachePersistence legacyJsonPersistence,
  Duration flushDebounce = const Duration(seconds: 2),
  String dbFileName = 'daostream_events_v1.sqlite',
  AppLogger? logger,
  CatalogKeyRing? keyRing,
}) {
  return PersistentLocalEventStore(
    delegate: IndexedLocalEventStore(
      workMapper: WorkMapper(keyRing: keyRing),
      chapterMapper: ChapterMapper(keyRing: keyRing),
    ),
    persistence: legacyJsonPersistence,
    flushDebounce: flushDebounce,
    logger: logger,
  );
}

import 'cache_persistence_stub.dart'
    if (dart.library.io) 'cache_persistence_io.dart' as impl;

/// Contrato de persistência de snapshot do cache local (disco nativo ou memória/web).
abstract interface class ICachePersistence {
  Future<String?> readSnapshot();
  Future<void> writeSnapshot(String content);
  Future<void> deleteSnapshot();
  Future<int> snapshotSizeBytes();
}

ICachePersistence createDefaultCachePersistence({
  String? customDirectoryPath,
  String fileName = 'daostream_events_v1.json',
}) => impl.createPlatformCachePersistence(
  customDirectoryPath: customDirectoryPath,
  fileName: fileName,
);

import 'dart:convert';

import 'cache_persistence.dart';

/// Fallback em memória para plataformas sem `dart:io` (ex.: Web).
class MemoryCachePersistence implements ICachePersistence {
  String? _content;

  @override
  Future<String?> readSnapshot() async => _content;

  @override
  Future<void> writeSnapshot(String content) async {
    _content = content;
  }

  @override
  Future<void> deleteSnapshot() async {
    _content = null;
  }

  @override
  Future<int> snapshotSizeBytes() async =>
      _content == null ? 0 : utf8.encode(_content!).length;
}

ICachePersistence createPlatformCachePersistence({
  String? customDirectoryPath,
  String fileName = 'daostream_events_v1.json',
}) => MemoryCachePersistence();

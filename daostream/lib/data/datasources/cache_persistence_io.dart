import 'dart:io';

import 'cache_persistence.dart';

/// Persistência em disco com escrita atômica (`*.tmp` + rename) para evitar
/// corrupção do snapshot caso o app seja encerrado durante a gravação.
class FileCachePersistence implements ICachePersistence {
  final Directory _directory;
  final String _fileName;

  FileCachePersistence({
    required Directory directory,
    String fileName = 'daostream_events_v1.json',
  }) : _directory = directory,
       _fileName = fileName;

  File get _targetFile =>
      File('${_directory.path}${Platform.pathSeparator}$_fileName');

  File get _tempFile =>
      File('${_directory.path}${Platform.pathSeparator}$_fileName.tmp');

  @override
  Future<String?> readSnapshot() async {
    final file = _targetFile;
    if (!await file.exists()) return null;
    final content = await file.readAsString();
    return content.trim().isEmpty ? null : content;
  }

  @override
  Future<void> writeSnapshot(String content) async {
    if (!await _directory.exists()) {
      await _directory.create(recursive: true);
    }
    final temp = _tempFile;
    await temp.writeAsString(content, flush: true);
    await temp.rename(_targetFile.path);
  }

  @override
  Future<void> deleteSnapshot() async {
    if (await _targetFile.exists()) {
      await _targetFile.delete();
    }
    if (await _tempFile.exists()) {
      await _tempFile.delete();
    }
  }

  @override
  Future<int> snapshotSizeBytes() async {
    final file = _targetFile;
    if (!await file.exists()) return 0;
    return file.length();
  }
}

ICachePersistence createPlatformCachePersistence({
  String? customDirectoryPath,
  String fileName = 'daostream_events_v1.json',
}) {
  final dir = customDirectoryPath != null && customDirectoryPath.isNotEmpty
      ? Directory(customDirectoryPath)
      : Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}daostream_cache',
        );
  return FileCachePersistence(directory: dir, fileName: fileName);
}

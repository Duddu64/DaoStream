import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'offline_chapter_models.dart';

export 'offline_chapter_models.dart';

const MethodChannel _storageChannel = MethodChannel('app.daostream/updater');

class DiskOfflineChapterStorage implements IOfflineChapterStorage {
  final String? overrideBaseDirPath;
  Directory? _cachedBaseDir;

  DiskOfflineChapterStorage({this.overrideBaseDirPath});

  @override
  bool get isSupported => true;

  Future<Directory> _baseDir() async {
    if (_cachedBaseDir != null) return _cachedBaseDir!;

    if (overrideBaseDirPath != null && overrideBaseDirPath!.trim().isNotEmpty) {
      final dir = Directory(overrideBaseDirPath!);
      if (!await dir.exists()) await dir.create(recursive: true);
      _cachedBaseDir = dir;
      return dir;
    }

    if (Platform.isAndroid) {
      try {
        final path = await _storageChannel.invokeMethod<String>(
          'getOfflineStorageDir',
        );
        if (path != null && path.trim().isNotEmpty) {
          final dir = Directory(path);
          if (!await dir.exists()) await dir.create(recursive: true);
          _cachedBaseDir = dir;
          return dir;
        }
      } catch (_) {
        // Fallback para systemTemp em ambientes sem canal nativo.
      }
    }

    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}daostream_offline',
    );
    if (!await dir.exists()) await dir.create(recursive: true);
    _cachedBaseDir = dir;
    return dir;
  }

  String _chapterDirName(String chapterKey) {
    final hash = sha256.convert(utf8.encode(chapterKey)).toString();
    return hash.substring(0, 20);
  }

  Future<Directory> _chapterDir(String chapterKey) async {
    final base = await _baseDir();
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}${_chapterDirName(chapterKey)}',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _indexFile() async {
    final base = await _baseDir();
    return File('${base.path}${Platform.pathSeparator}index_v1.json');
  }

  @override
  Future<Map<String, DownloadedChapterRecord>> loadIndex() async {
    try {
      final file = await _indexFile();
      if (!await file.exists()) return const {};
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const {};
      final rawChapters = decoded['chapters'];
      if (rawChapters is! List) return const {};

      final map = <String, DownloadedChapterRecord>{};
      for (final item in rawChapters) {
        if (item is! Map<String, dynamic>) continue;
        final record = DownloadedChapterRecord.tryFromJson(item);
        if (record == null) continue;
        if (await allFilesExist(record.pageFilePaths)) {
          map[record.chapterKey] = record;
        }
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<void> saveIndex(Map<String, DownloadedChapterRecord> records) async {
    final file = await _indexFile();
    final tmp = File('${file.path}.tmp');
    final payload = jsonEncode(<String, dynamic>{
      'v': 1,
      'chapters': records.values.map((r) => r.toJson()).toList(growable: false),
    });
    await tmp.writeAsString(payload, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }

  @override
  Future<String> writePageBytes({
    required String chapterKey,
    required int pageIndex,
    required List<int> bytes,
  }) async {
    final dir = await _chapterDir(chapterKey);
    final padded = pageIndex.toString().padLeft(4, '0');
    final file = File('${dir.path}${Platform.pathSeparator}page_$padded.img');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  @override
  Future<bool> allFilesExist(List<String> paths) async {
    if (paths.isEmpty) return false;
    for (final p in paths) {
      if (!await File(p).exists()) return false;
    }
    return true;
  }

  @override
  Future<void> deleteChapterFolder(String chapterKey) async {
    try {
      final base = await _baseDir();
      final dir = Directory(
        '${base.path}${Platform.pathSeparator}${_chapterDirName(chapterKey)}',
      );
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // Ignora erro de limpeza.
    }
  }

  @override
  Future<void> clearAll() async {
    try {
      final base = await _baseDir();
      if (await base.exists()) {
        await base.delete(recursive: true);
      }
      await base.create(recursive: true);
    } catch (_) {
      // Ignora erro de limpeza.
    }
  }
}

IOfflineChapterStorage createDefaultOfflineChapterStorage() =>
    DiskOfflineChapterStorage();

ImageProvider? buildOfflinePageImageProvider(
  String localPath, {
  int? cacheWidth,
}) {
  if (localPath.trim().isEmpty) return null;
  final file = File(localPath);
  return ResizeImage.resizeIfNeeded(cacheWidth, null, FileImage(file));
}

Future<Uint8List?> readOfflinePageBytes(String localPath) async {
  if (localPath.trim().isEmpty) return null;
  try {
    final file = File(localPath);
    if (!await file.exists()) return null;
    return await file.readAsBytes();
  } catch (_) {
    return null;
  }
}

import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'offline_chapter_models.dart';

export 'offline_chapter_models.dart';

class UnsupportedOfflineChapterStorage implements IOfflineChapterStorage {
  @override
  bool get isSupported => false;

  @override
  Future<Map<String, DownloadedChapterRecord>> loadIndex() async => const {};

  @override
  Future<void> saveIndex(Map<String, DownloadedChapterRecord> records) async {}

  @override
  Future<String> writePageBytes({
    required String chapterKey,
    required int pageIndex,
    required List<int> bytes,
  }) {
    throw UnsupportedError(
      'Downloads offline não são suportados na versão Web.',
    );
  }

  @override
  Future<bool> allFilesExist(List<String> paths) async => false;

  @override
  Future<void> deleteChapterFolder(String chapterKey) async {}

  @override
  Future<void> clearAll() async {}
}

IOfflineChapterStorage createDefaultOfflineChapterStorage() =>
    UnsupportedOfflineChapterStorage();

ImageProvider? buildOfflinePageImageProvider(
  String localPath, {
  int? cacheWidth,
}) => null;

Future<Uint8List?> readOfflinePageBytes(String localPath) async => null;

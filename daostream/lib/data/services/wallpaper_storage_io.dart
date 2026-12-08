import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

Future<String?> saveCustomWallpaperBytes(
  Uint8List bytes, {
  String extension = 'jpg',
}) async {
  final dir = Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}daostream_cache${Platform.pathSeparator}wallpapers',
  );
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final cleanExt = extension.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  final ext = cleanExt.isEmpty ? 'jpg' : cleanExt.toLowerCase();
  final target = File(
    '${dir.path}${Platform.pathSeparator}custom_wallpaper_${DateTime.now().millisecondsSinceEpoch}.$ext',
  );
  await target.writeAsBytes(bytes, flush: true);
  return target.path;
}

ImageProvider? buildLocalWallpaperImageProvider(
  String filePath, {
  int? cacheWidth,
}) {
  final file = File(filePath);
  if (!file.existsSync()) return null;
  final base = FileImage(file);
  if (cacheWidth != null && cacheWidth > 0) {
    return ResizeImage.resizeIfNeeded(cacheWidth, null, base);
  }
  return base;
}

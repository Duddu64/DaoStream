import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'wallpaper_storage_stub.dart'
    if (dart.library.io) 'wallpaper_storage_io.dart' as impl;

/// Salva bytes de um wallpaper escolhido na galeria em armazenamento local
/// persistente, retornando o caminho salvo (ou `null` em plataformas sem FS).
Future<String?> saveCustomWallpaperBytes(
  Uint8List bytes, {
  String extension = 'jpg',
}) => impl.saveCustomWallpaperBytes(bytes, extension: extension);

/// Constrói um [ImageProvider] para arquivo local de wallpaper de forma segura
/// multiplataforma (retorna `null` na Web ou se o arquivo não existir).
ImageProvider? buildLocalWallpaperImageProvider(
  String filePath, {
  int? cacheWidth,
}) => impl.buildLocalWallpaperImageProvider(filePath, cacheWidth: cacheWidth);

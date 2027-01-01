import 'dart:io';

import 'local_file_reader.dart';

bool get isLocalFileUploadSupported => true;

Future<LocalImagePayload> readLocalImageFile(
  String filePath, {
  int maxBytes = 15 * 1024 * 1024,
}) async {
  final trimmed = filePath.trim().replaceAll('"', '');
  if (trimmed.isEmpty) {
    throw ArgumentError('Caminho do arquivo não pode ser vazio.');
  }

  final file = File(trimmed);
  if (!await file.exists()) {
    throw FileSystemException('Arquivo não encontrado.', trimmed);
  }

  final length = await file.length();
  if (length <= 0) {
    throw const FormatException('Arquivo de imagem vazio.');
  }
  if (length > maxBytes) {
    throw RangeError(
      'Arquivo excede o limite máximo de ${maxBytes ~/ (1024 * 1024)} MB.',
    );
  }

  final bytes = await file.readAsBytes();
  final mime = detectImageMimeFromBytes(bytes);
  if (mime == null) {
    throw const FormatException(
      'Formato não suportado. Use imagens PNG, JPEG, WebP ou AVIF válidas.',
    );
  }

  final fileName = file.uri.pathSegments.isNotEmpty
      ? file.uri.pathSegments.last
      : 'image';

  return LocalImagePayload(bytes: bytes, mimeType: mime, fileName: fileName);
}

Future<String> readLocalTextFile(
  String filePath, {
  int maxBytes = 10 * 1024 * 1024,
}) async {
  final trimmed = filePath.trim().replaceAll('"', '');
  if (trimmed.isEmpty) {
    throw ArgumentError('Caminho do arquivo não pode ser vazio.');
  }
  final file = File(trimmed);
  if (!await file.exists()) {
    throw FileSystemException('Arquivo não encontrado.', trimmed);
  }
  final length = await file.length();
  if (length <= 0) {
    throw const FormatException('Arquivo vazio.');
  }
  if (length > maxBytes) {
    throw RangeError(
      'Arquivo excede o limite máximo de ${maxBytes ~/ (1024 * 1024)} MB.',
    );
  }
  return file.readAsString();
}

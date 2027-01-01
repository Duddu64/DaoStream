import 'dart:typed_data';

import 'local_file_reader_stub.dart'
    if (dart.library.io) 'local_file_reader_io.dart' as impl;

class LocalImagePayload {
  final Uint8List bytes;
  final String mimeType;
  final String fileName;

  const LocalImagePayload({
    required this.bytes,
    required this.mimeType,
    required this.fileName,
  });
}

/// Detecta o tipo MIME de imagem pelos *magic bytes* (independente da extensão)
/// para prevenir upload acidental ou malicioso de arquivos não-imagem.
String? detectImageMimeFromBytes(Uint8List bytes) {
  if (bytes.length < 12) return null;

  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }

  // JPEG: FF D8 FF
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
    return 'image/jpeg';
  }

  // WebP: "RIFF" .... "WEBP"
  if (bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }

  // AVIF / ISO BMFF: .... "ftypavif" ou "ftypavis"
  if (bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70 &&
      bytes[8] == 0x61 &&
      bytes[9] == 0x76 &&
      bytes[10] == 0x69 &&
      (bytes[11] == 0x66 || bytes[11] == 0x73)) {
    return 'image/avif';
  }

  return null;
}

/// Valida tamanho e *magic bytes* de uma imagem já carregada em memória
/// (ex.: via `file_picker` com `withData: true` em Web, Desktop ou Mobile).
LocalImagePayload validateImageBytes(
  Uint8List bytes, {
  required String fileName,
  int maxBytes = 15 * 1024 * 1024,
}) {
  if (bytes.isEmpty) {
    throw const FormatException('Arquivo de imagem vazio.');
  }
  if (bytes.length > maxBytes) {
    throw RangeError(
      'Arquivo excede o limite máximo de ${maxBytes ~/ (1024 * 1024)} MB.',
    );
  }
  final mime = detectImageMimeFromBytes(bytes);
  if (mime == null) {
    throw FormatException(
      'Formato não suportado em "$fileName". Use imagens PNG, JPEG, WebP ou AVIF válidas.',
    );
  }
  return LocalImagePayload(bytes: bytes, mimeType: mime, fileName: fileName);
}

class LocalVideoPayload {
  final Uint8List bytes;
  final String mimeType;
  final String fileName;

  const LocalVideoPayload({
    required this.bytes,
    required this.mimeType,
    required this.fileName,
  });

  double get sizeMb => bytes.length / (1024 * 1024);
}

/// Detecta o tipo MIME de vídeo pelos *magic bytes* (MP4/ISO BMFF `ftyp` ou
/// WebM/Matroska EBML `1A 45 DF A3`), impedindo upload de binários inválidos.
String? detectVideoMimeFromBytes(Uint8List bytes) {
  if (bytes.length < 12) return null;

  // MP4 / ISO BMFF: bytes[4..7] == 'ftyp' (66 74 79 70)
  if (bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    // Rejeita imagens AVIF (ftypavif / ftypavis)
    final isAvif =
        bytes[8] == 0x61 &&
        bytes[9] == 0x76 &&
        bytes[10] == 0x69 &&
        (bytes[11] == 0x66 || bytes[11] == 0x73);
    if (!isAvif) return 'video/mp4';
  }

  // WebM / Matroska EBML header: 1A 45 DF A3
  if (bytes[0] == 0x1A &&
      bytes[1] == 0x45 &&
      bytes[2] == 0xDF &&
      bytes[3] == 0xA3) {
    return 'video/webm';
  }

  return null;
}

/// Valida tamanho (padrão 25 MB para servidores Blossom públicos) e *magic bytes*
/// de um vídeo local antes do upload.
LocalVideoPayload validateVideoBytes(
  Uint8List bytes, {
  required String fileName,
  int maxBytes = 25 * 1024 * 1024,
}) {
  if (bytes.isEmpty) {
    throw const FormatException('Arquivo de vídeo vazio.');
  }
  if (bytes.length > maxBytes) {
    throw RangeError(
      'Vídeo excede o limite máximo de ${maxBytes ~/ (1024 * 1024)} MB.',
    );
  }
  final mime = detectVideoMimeFromBytes(bytes);
  if (mime == null) {
    throw FormatException(
      'Formato não suportado em "$fileName". Envie vídeos MP4 (H.264) ou WebM válidos.',
    );
  }
  return LocalVideoPayload(bytes: bytes, mimeType: mime, fileName: fileName);
}

bool get isLocalFileUploadSupported => impl.isLocalFileUploadSupported;

Future<LocalImagePayload> readLocalImageFile(
  String filePath, {
  int maxBytes = 15 * 1024 * 1024,
}) => impl.readLocalImageFile(filePath, maxBytes: maxBytes);

Future<String> readLocalTextFile(
  String filePath, {
  int maxBytes = 10 * 1024 * 1024,
}) => impl.readLocalTextFile(filePath, maxBytes: maxBytes);

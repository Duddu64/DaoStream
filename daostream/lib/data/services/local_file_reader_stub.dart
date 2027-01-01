import 'local_file_reader.dart';

bool get isLocalFileUploadSupported => false;

Future<LocalImagePayload> readLocalImageFile(
  String filePath, {
  int maxBytes = 15 * 1024 * 1024,
}) {
  throw UnsupportedError(
    'Leitura direta por caminho de arquivo não é suportada no Flutter Web.',
  );
}

Future<String> readLocalTextFile(
  String filePath, {
  int maxBytes = 10 * 1024 * 1024,
}) {
  throw UnsupportedError(
    'Leitura direta por caminho de arquivo não é suportada no Flutter Web.',
  );
}

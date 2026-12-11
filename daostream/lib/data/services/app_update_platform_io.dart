import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

typedef UpdateDownloadProgress = void Function(int receivedBytes, int totalBytes);

class InstalledAppVersion {
  final String versionName;
  final int buildNumber;

  const InstalledAppVersion({
    required this.versionName,
    required this.buildNumber,
  });
}

enum UpdatePlatformKind { android, windows, linux, macos, ios, web }

const MethodChannel _updaterChannel = MethodChannel('app.daostream/updater');

UpdatePlatformKind currentUpdatePlatform() {
  if (Platform.isAndroid) return UpdatePlatformKind.android;
  if (Platform.isWindows) return UpdatePlatformKind.windows;
  if (Platform.isLinux) return UpdatePlatformKind.linux;
  if (Platform.isMacOS) return UpdatePlatformKind.macos;
  if (Platform.isIOS) return UpdatePlatformKind.ios;
  return UpdatePlatformKind.web;
}

Future<InstalledAppVersion> readInstalledAppVersion({
  required String fallbackVersion,
  required int fallbackBuildNumber,
}) async {
  if (Platform.isAndroid) {
    try {
      final raw = await _updaterChannel.invokeMapMethod<String, dynamic>(
        'getAppVersion',
      );
      final name = raw?['versionName'];
      final code = raw?['versionCode'];
      if (name is String && name.trim().isNotEmpty) {
        return InstalledAppVersion(
          versionName: name.trim(),
          buildNumber: code is num ? code.toInt() : fallbackBuildNumber,
        );
      }
    } catch (_) {
      // Fallback para constante de build em testes/ambientes sem canal nativo.
    }
  }
  return InstalledAppVersion(
    versionName: fallbackVersion,
    buildNumber: fallbackBuildNumber,
  );
}

Future<Directory> _resolveUpdateDirectory() async {
  if (Platform.isAndroid) {
    try {
      final path = await _updaterChannel.invokeMethod<String>(
        'getUpdateCacheDir',
      );
      if (path != null && path.trim().isNotEmpty) {
        final dir = Directory(path);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      }
    } catch (_) {
      // Fallback para systemTemp.
    }
  }
  final dir = Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}daostream_updates',
  );
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}

String _sanitizeFileName(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  if (cleaned.isEmpty) return 'daostream_update.bin';
  return cleaned;
}

/// Faz download em streaming de [downloadUrl] para o cache privado de updates,
/// reportando progresso em tempo real e validando SHA-256 quando fornecido.
Future<String> downloadReleaseAssetToFile({
  required http.Client client,
  required String downloadUrl,
  required String fileName,
  String? expectedSha256,
  UpdateDownloadProgress? onProgress,
}) async {
  final uri = Uri.parse(downloadUrl);
  if (uri.scheme != 'https') {
    throw const FormatException('A URL de atualização precisa usar HTTPS.');
  }

  final dir = await _resolveUpdateDirectory();
  final safeName = _sanitizeFileName(fileName);
  final tempFile = File('${dir.path}${Platform.pathSeparator}$safeName.part');
  final finalFile = File('${dir.path}${Platform.pathSeparator}$safeName');

  final request = http.Request('GET', uri)
    ..headers['User-Agent'] = 'DaoStream/Updater';
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 30));

  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw HttpException(
      'Falha ao baixar atualização (HTTP ${response.statusCode}).',
      uri: uri,
    );
  }

  final totalBytes = response.contentLength ?? -1;
  var receivedBytes = 0;

  final sink = tempFile.openWrite();
  final digestSink = _DigestAccumulator();
  final hashInput = sha256.startChunkedConversion(digestSink);

  try {
    await for (final chunk in response.stream) {
      sink.add(chunk);
      hashInput.add(chunk);
      receivedBytes += chunk.length;
      onProgress?.call(receivedBytes, totalBytes);
    }
    await sink.flush();
    await sink.close();
    hashInput.close();
  } catch (_) {
    await sink.close();
    if (await tempFile.exists()) {
      await tempFile.delete();
    }
    rethrow;
  }

  if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
    final actual = digestSink.digest.toString().toLowerCase();
    final expected = expectedSha256.trim().toLowerCase();
    if (actual != expected) {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      throw const FormatException(
        'Falha na verificação de integridade SHA-256 do arquivo baixado.',
      );
    }
  }

  if (await finalFile.exists()) {
    await finalFile.delete();
  }
  await tempFile.rename(finalFile.path);
  return finalFile.path;
}

Future<bool> canInstallPackagesNatively() async {
  if (Platform.isAndroid) {
    try {
      final ok = await _updaterChannel.invokeMethod<bool>(
        'canRequestPackageInstalls',
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
  if (Platform.isWindows) return true;
  return false;
}

Future<bool> openInstallPermissionSettings() async {
  if (!Platform.isAndroid) return false;
  try {
    final ok = await _updaterChannel.invokeMethod<bool>(
      'openInstallPermissionSettings',
    );
    return ok ?? false;
  } catch (_) {
    return false;
  }
}

Future<bool> triggerNativeInstall(String filePath) async {
  if (Platform.isAndroid) {
    try {
      final ok = await _updaterChannel.invokeMethod<bool>(
        'installApk',
        <String, dynamic>{'path': filePath},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
  if (Platform.isWindows) {
    try {
      await Process.start('explorer.exe', <String>['/select,', filePath]);
      return true;
    } catch (_) {
      return false;
    }
  }
  return false;
}

class _DigestAccumulator implements Sink<Digest> {
  Digest? _digest;

  Digest get digest => _digest!;

  @override
  void add(Digest data) => _digest = data;

  @override
  void close() {}
}

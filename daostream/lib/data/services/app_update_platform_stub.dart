import 'package:http/http.dart' as http;

/// Callback de progresso de download (`receivedBytes`, `totalBytes` ou -1 se desconhecido).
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

UpdatePlatformKind currentUpdatePlatform() => UpdatePlatformKind.web;

Future<InstalledAppVersion> readInstalledAppVersion({
  required String fallbackVersion,
  required int fallbackBuildNumber,
}) async {
  return InstalledAppVersion(
    versionName: fallbackVersion,
    buildNumber: fallbackBuildNumber,
  );
}

Future<String> downloadReleaseAssetToFile({
  required http.Client client,
  required String downloadUrl,
  required String fileName,
  String? expectedSha256,
  UpdateDownloadProgress? onProgress,
}) {
  throw UnsupportedError(
    'Download local de instalador não é suportado nesta plataforma.',
  );
}

Future<bool> canInstallPackagesNatively() async => false;

Future<bool> openInstallPermissionSettings() async => false;

Future<bool> triggerNativeInstall(String filePath) async => false;

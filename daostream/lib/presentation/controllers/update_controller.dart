import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../data/services/app_update_service.dart';

enum AppUpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  permissionRequired,
  downloading,
  readyToInstall,
  error,
}

class AppUpdateState {
  final AppUpdatePhase phase;
  final AppSemver installedVersion;
  final AppReleaseInfo? release;
  final double? downloadProgress;
  final int receivedBytes;
  final int totalBytes;
  final String? downloadedFilePath;
  final String? dismissedTag;
  final String? errorMessage;

  const AppUpdateState({
    this.phase = AppUpdatePhase.idle,
    this.installedVersion = const AppSemver(
      major: 0,
      minor: 1,
      patch: 0,
      build: 1,
    ),
    this.release,
    this.downloadProgress,
    this.receivedBytes = 0,
    this.totalBytes = -1,
    this.downloadedFilePath,
    this.dismissedTag,
    this.errorMessage,
  });

  bool get hasVisibleBanner =>
      release != null &&
      phase == AppUpdatePhase.available &&
      dismissedTag != release!.tagName;

  bool get isBusy =>
      phase == AppUpdatePhase.checking || phase == AppUpdatePhase.downloading;

  AppUpdateState copyWith({
    AppUpdatePhase? phase,
    AppSemver? installedVersion,
    AppReleaseInfo? release,
    bool clearRelease = false,
    double? downloadProgress,
    bool clearProgress = false,
    int? receivedBytes,
    int? totalBytes,
    String? downloadedFilePath,
    bool clearDownloadedFile = false,
    String? dismissedTag,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AppUpdateState(
      phase: phase ?? this.phase,
      installedVersion: installedVersion ?? this.installedVersion,
      release: clearRelease ? null : (release ?? this.release),
      downloadProgress: clearProgress
          ? null
          : (downloadProgress ?? this.downloadProgress),
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedFilePath: clearDownloadedFile
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      dismissedTag: dismissedTag ?? this.dismissedTag,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Permite desativar a checagem automática silenciosa na inicialização (ex.: em testes).
final appUpdateAutoCheckEnabledProvider = Provider<bool>((ref) => true);

class AppUpdateController extends Notifier<AppUpdateState> {
  bool _autoCheckTriggered = false;

  @override
  AppUpdateState build() {
    unawaited(_hydrateInstalledVersion());
    return const AppUpdateState();
  }

  Future<void> _hydrateInstalledVersion() async {
    try {
      final installed = await ref
          .read(appUpdateServiceProvider)
          .getInstalledVersion();
      state = state.copyWith(installedVersion: installed);
    } catch (e) {
      // Mantém versão padrão de build.
      ref.read(appLoggerProvider).warning(
        'AppUpdateController',
        'Failed to hydrate installed app version (keeping build default)',
        error: e,
      );
    }
  }

  /// Executa checagem silenciosa uma única vez na abertura do app.
  Future<void> checkOnStartupIfEnabled() async {
    if (_autoCheckTriggered) return;
    _autoCheckTriggered = true;
    if (!ref.read(appUpdateAutoCheckEnabledProvider)) return;
    await checkForUpdates(silent: true);
  }

  Future<void> checkForUpdates({bool silent = false}) async {
    if (state.isBusy) return;
    if (!silent) {
      state = state.copyWith(
        phase: AppUpdatePhase.checking,
        clearError: true,
      );
    }

    try {
      final result = await ref.read(appUpdateServiceProvider).checkForUpdates();
      if (result.hasUpdate && result.latestRelease != null) {
        state = state.copyWith(
          phase: AppUpdatePhase.available,
          installedVersion: result.installedVersion,
          release: result.latestRelease,
          clearError: true,
        );
      } else {
        state = state.copyWith(
          phase: silent ? AppUpdatePhase.idle : AppUpdatePhase.upToDate,
          installedVersion: result.installedVersion,
          release: result.latestRelease,
          clearError: true,
        );
      }
    } catch (e) {
      if (silent) {
        // Silencioso quando offline ou sem release publicada ainda.
        return;
      }
      state = state.copyWith(
        phase: AppUpdatePhase.error,
        errorMessage: 'Não foi possível verificar atualizações: $e',
      );
    }
  }

  void dismissBannerForCurrentRelease() {
    final tag = state.release?.tagName;
    if (tag == null) return;
    state = state.copyWith(dismissedTag: tag);
  }

  /// Baixa o instalador da versão disponível e dispara o instalador nativo.
  Future<bool> downloadAndInstall() async {
    final release = state.release;
    if (release == null || !release.hasDirectDownload) return false;

    final service = ref.read(appUpdateServiceProvider);
    final canInstall = await service.canInstallNatively();
    if (!canInstall) {
      state = state.copyWith(
        phase: AppUpdatePhase.permissionRequired,
        clearError: true,
      );
      return false;
    }

    state = state.copyWith(
      phase: AppUpdatePhase.downloading,
      downloadProgress: 0.0,
      receivedBytes: 0,
      totalBytes: release.assetSizeBytes ?? -1,
      clearError: true,
    );

    try {
      final filePath = await service.downloadUpdate(
        release: release,
        onProgress: (received, total) {
          final effectiveTotal = total > 0
              ? total
              : (release.assetSizeBytes ?? -1);
          final progress = effectiveTotal > 0
              ? (received / effectiveTotal).clamp(0.0, 1.0)
              : null;
          state = state.copyWith(
            phase: AppUpdatePhase.downloading,
            receivedBytes: received,
            totalBytes: effectiveTotal,
            downloadProgress: progress,
          );
        },
      );

      state = state.copyWith(
        phase: AppUpdatePhase.readyToInstall,
        downloadProgress: 1.0,
        downloadedFilePath: filePath,
      );

      final launched = await service.installDownloadedFile(filePath);
      if (!launched) {
        state = state.copyWith(
          phase: AppUpdatePhase.error,
          errorMessage:
              'Arquivo baixado, mas o sistema não conseguiu iniciar o instalador automaticamente.',
        );
      }
      return launched;
    } catch (e) {
      state = state.copyWith(
        phase: AppUpdatePhase.error,
        clearProgress: true,
        errorMessage: 'Erro ao baixar atualização: $e',
      );
      return false;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    await ref.read(appUpdateServiceProvider).openInstallSettings();
    state = state.copyWith(phase: AppUpdatePhase.available);
  }

  Future<bool> retryInstallDownloadedFile() async {
    final path = state.downloadedFilePath;
    if (path == null) return false;
    return ref.read(appUpdateServiceProvider).installDownloadedFile(path);
  }
}

final appUpdateControllerProvider =
    NotifierProvider<AppUpdateController, AppUpdateState>(
      AppUpdateController.new,
    );

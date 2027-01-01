import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../data/services/device_hardware_service.dart';
import '../controllers/offline_download_controller.dart';
import '../screens/downloads_screen.dart';

/// Estado de conectividade do dispositivo no mobile (`true` = offline).
/// Pausa automaticamente o polling de 15s quando o app vai para segundo plano
/// (economizando bateria) e revalida imediatamente ao retornar ao primeiro plano.
class DeviceOfflineNotifier extends Notifier<bool> {
  Timer? _pollTimer;
  AppLifecycleListener? _lifecycleListener;
  bool _disposed = false;

  bool get _supportsMobilePolling =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @visibleForTesting
  bool get isPollingActive => _pollTimer != null;

  @override
  bool build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _stopPolling();
      _lifecycleListener?.dispose();
      _lifecycleListener = null;
    });

    if (_supportsMobilePolling) {
      _lifecycleListener = AppLifecycleListener(
        onResume: () => handleLifecycleChange(AppLifecycleState.resumed),
        onPause: () => handleLifecycleChange(AppLifecycleState.paused),
        onHide: () => handleLifecycleChange(AppLifecycleState.hidden),
      );
      unawaited(_probe());
      _startPolling();
    }
    return false;
  }

  void _startPolling() {
    if (_disposed || _pollTimer != null) return;
    _pollTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_probe()),
    );
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  @visibleForTesting
  void handleLifecycleChange(AppLifecycleState lifecycleState) {
    if (_disposed) return;
    if (lifecycleState == AppLifecycleState.resumed) {
      unawaited(_probe());
      _startPolling();
    } else if (lifecycleState == AppLifecycleState.paused ||
        lifecycleState == AppLifecycleState.hidden ||
        lifecycleState == AppLifecycleState.detached) {
      _stopPolling();
    }
  }

  Future<bool> refresh() async {
    final online = await _probe();
    if (online) {
      unawaited(ref.read(nostrDataSourceProvider).initRelays());
    }
    return online;
  }

  void setOfflineForTesting(bool offline) {
    state = offline;
  }

  Future<bool> _probe() async {
    if (_disposed) return !state;
    final online = await ref.read(deviceHardwareServiceProvider).checkIsOnline();
    if (!_disposed && state != !online) {
      state = !online;
    }
    return online;
  }
}

final deviceOfflineProvider = NotifierProvider<DeviceOfflineNotifier, bool>(
  DeviceOfflineNotifier.new,
);

/// Faixa discreta exibida no topo do [AppShell] quando o celular fica sem
/// internet, oferecendo atalho em 1 toque para **Downloads Offline**.
class OfflineStatusBanner extends ConsumerWidget {
  const OfflineStatusBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOffline = ref.watch(deviceOfflineProvider);
    if (!isOffline) return const SizedBox.shrink();

    final downloads = ref.watch(offlineDownloadControllerProvider);
    final downloadedCount = downloads.totalDownloadedChapters;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Material(
      color: cs.errorContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            children: [
              Icon(
                Icons.wifi_off_rounded,
                size: 18,
                color: cs.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  downloadedCount > 0
                      ? 'Sem internet • $downloadedCount cap. disponíveis offline'
                      : 'Sem conexão com a internet',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onErrorContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const DownloadsScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.download_done_rounded, size: 16),
                label: const Text('Downloads'),
                style: TextButton.styleFrom(
                  foregroundColor: cs.onErrorContainer,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              IconButton(
                tooltip: 'Verificar conexão',
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 18,
                  color: cs.onErrorContainer,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    ref.read(deviceOfflineProvider.notifier).refresh(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

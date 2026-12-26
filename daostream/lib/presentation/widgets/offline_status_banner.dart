import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../data/services/device_hardware_service.dart';
import '../controllers/offline_download_controller.dart';
import '../screens/downloads_screen.dart';

/// Estado de conectividade do dispositivo no mobile (`true` = offline).
class DeviceOfflineNotifier extends Notifier<bool> {
  Timer? _pollTimer;

  @override
  bool build() {
    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
    });

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_probe());
      _pollTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) => unawaited(_probe()),
      );
    }
    return false;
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
    final online = await ref.read(deviceHardwareServiceProvider).checkIsOnline();
    if (state != !online) {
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

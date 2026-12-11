import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/external_url_launcher.dart';
import '../controllers/update_controller.dart';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '—';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  final kb = bytes / 1024;
  return '${kb.toStringAsFixed(0)} KB';
}

/// Banner discreto exibido no topo do [AppShell] quando há nova versão disponível.
class UpdateAvailableBanner extends ConsumerWidget {
  const UpdateAvailableBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(appUpdateControllerProvider);
    if (!updateState.hasVisibleBanner) return const SizedBox.shrink();

    final release = updateState.release!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Material(
      color: cs.primaryContainer.withValues(alpha: 0.92),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.system_update_rounded,
                size: 18,
                color: cs.onPrimaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Nova versão ${release.version.display} disponível!',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onPrimaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const UpdateDialog(),
                ),
                child: const Text('Atualizar'),
              ),
              IconButton(
                tooltip: 'Lembrar depois',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.close,
                  size: 16,
                  color: cs.onPrimaryContainer,
                ),
                onPressed: () => ref
                    .read(appUpdateControllerProvider.notifier)
                    .dismissBannerForCurrentRelease(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Diálogo completo de atualização in-app (changelog, progresso, SHA-256 e instalador).
class UpdateDialog extends ConsumerWidget {
  const UpdateDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateControllerProvider);
    final release = state.release;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    if (release == null) {
      return AlertDialog(
        title: const Text('Atualizações'),
        content: const Text('Nenhuma atualização disponível no momento.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Fechar'),
          ),
        ],
      );
    }

    final isDownloading = state.phase == AppUpdatePhase.downloading;
    final isReady = state.phase == AppUpdatePhase.readyToInstall;
    final needsPermission = state.phase == AppUpdatePhase.permissionRequired;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.system_update_rounded, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              release.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    label: Text(
                      '${state.installedVersion.display} → ${release.version.display}',
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  if (release.assetSizeBytes != null &&
                      release.assetSizeBytes! > 0)
                    Chip(
                      avatar: const Icon(Icons.download_outlined, size: 15),
                      label: Text(_formatBytes(release.assetSizeBytes!)),
                      visualDensity: VisualDensity.compact,
                    ),
                  if (release.expectedSha256 != null)
                    Chip(
                      avatar: Icon(
                        Icons.verified_user_outlined,
                        size: 15,
                        color: cs.primary,
                      ),
                      label: const Text('SHA-256 verificado'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Novidades',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 200),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    release.changelog,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
              if (needsPermission) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'No Android, autorize "Instalar apps desconhecidos" para o DaoStream e depois toque novamente em "Baixar e instalar".',
                  ),
                ),
              ],
              if (isDownloading) ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(value: state.downloadProgress),
                const SizedBox(height: 6),
                Text(
                  state.totalBytes > 0
                      ? 'Baixando... ${_formatBytes(state.receivedBytes)} / ${_formatBytes(state.totalBytes)}'
                      : 'Baixando... ${_formatBytes(state.receivedBytes)}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (isReady) ...[
                const SizedBox(height: 12),
                Text(
                  'Download concluído! Se o instalador não abrir automaticamente, toque em "Instalar agora".',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (state.errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  state.errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: isDownloading ? null : () => Navigator.of(context).pop(),
          child: const Text('Depois'),
        ),
        TextButton.icon(
          onPressed: () =>
              ref.read(safeUrlLauncherProvider)(release.releasePageUrl),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: const Text('GitHub'),
        ),
        if (needsPermission)
          FilledButton.icon(
            onPressed: () => ref
                .read(appUpdateControllerProvider.notifier)
                .openInstallPermissionSettings(),
            icon: const Icon(Icons.security_outlined, size: 18),
            label: const Text('Autorizar instalação'),
          )
        else if (isReady)
          FilledButton.icon(
            onPressed: () => ref
                .read(appUpdateControllerProvider.notifier)
                .retryInstallDownloadedFile(),
            icon: const Icon(Icons.install_mobile_rounded, size: 18),
            label: const Text('Instalar agora'),
          )
        else if (release.hasDirectDownload)
          FilledButton.icon(
            onPressed: isDownloading
                ? null
                : () => ref
                      .read(appUpdateControllerProvider.notifier)
                      .downloadAndInstall(),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(isDownloading ? 'Baixando...' : 'Baixar e instalar'),
          )
        else
          FilledButton.icon(
            onPressed: () =>
                ref.read(safeUrlLauncherProvider)(release.releasePageUrl),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Baixar no GitHub'),
          ),
      ],
    );
  }
}

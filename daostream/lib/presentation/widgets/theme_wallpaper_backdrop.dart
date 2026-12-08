import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/performance/image_memory_tuning.dart';
import '../../data/services/wallpaper_storage.dart';
import '../controllers/theme_controller.dart';
import '../theme/theme_factory.dart';

/// Camada raiz otimizada de plano de fundo para o **Theme Factory**.
///
/// Boas práticas de desempenho:
/// - Isolada em um único [RepaintBoundary] fora dos scrollables (evita repaints
///   a cada frame de rolagem);
/// - Redimensiona a decodificação da imagem via `cacheWidth` para não estourar RAM;
/// - Aplica scrim escuro configurável (`wallpaperDim`) para preservar contraste
///   e legibilidade do texto sobre qualquer arte.
class ThemeWallpaperBackdrop extends ConsumerWidget {
  final Widget child;
  final DaoThemeConfig? overrideConfig;

  const ThemeWallpaperBackdrop({
    super.key,
    required this.child,
    this.overrideConfig,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DaoThemeConfig config =
        overrideConfig ?? ref.watch(daoThemeConfigProvider);
    if (!config.hasWallpaper) return child;

    final theme = Theme.of(context);
    final isLight = theme.brightness == Brightness.light;
    final scrimColor = isLight ? const Color(0xFFF7F8FA) : Colors.black;
    final cacheWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: 1200,
    );

    Widget? backgroundLayer;
    switch (config.wallpaperType) {
      case WallpaperSourceType.none:
        return child;
      case WallpaperSourceType.gradient:
        final preset = DaoWallpaperGradients.byId(config.wallpaperValue);
        if (preset != null) {
          backgroundLayer = DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: preset.colors,
              ),
            ),
          );
        }
        break;
      case WallpaperSourceType.asset:
        final path = config.wallpaperValue!;
        backgroundLayer = Image(
          image: ResizeImage.resizeIfNeeded(
            cacheWidth,
            null,
            AssetImage(path),
          ),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
        break;
      case WallpaperSourceType.file:
        final provider = buildLocalWallpaperImageProvider(
          config.wallpaperValue!,
          cacheWidth: cacheWidth,
        );
        if (provider != null) {
          backgroundLayer = Image(
            image: provider,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
        }
        break;
      case WallpaperSourceType.network:
        final url = config.wallpaperValue!;
        backgroundLayer = Image(
          image: ResizeImage.resizeIfNeeded(
            cacheWidth,
            null,
            NetworkImage(url),
          ),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
        break;
    }

    if (backgroundLayer == null) return child;

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: IgnorePointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                backgroundLayer,
                ColoredBox(
                  color: scrimColor.withValues(alpha: config.wallpaperDim),
                ),
              ],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

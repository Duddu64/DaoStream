import 'package:flutter/widgets.dart';

import '../config/app_config.dart';

/// Utilitário de ajuste de memória de imagens para leitura de webtoons/manhwas longos.
///
/// Evita OOM em dispositivos móveis ao:
/// 1. Limitar o `ImageCache` global do Flutter (`maximumSize` e `maximumSizeBytes`);
/// 2. Calcular `cacheWidth` proporcional ao viewport e DPR para que páginas de 4000px+
///    sejam decodificadas diretamente na resolução de tela.
abstract final class ImageMemoryTuning {
  static void applyGlobalLimits(AppConfig config) {
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSize = config.maxImageCacheEntries;
    cache.maximumSizeBytes = config.maxImageCacheBytes;
  }

  static int computeTargetWidthPx({
    required double logicalWidth,
    required double devicePixelRatio,
    int minWidthPx = 360,
    int maxWidthPx = 1440,
  }) {
    final raw = (logicalWidth * devicePixelRatio).round();
    return raw.clamp(minWidthPx, maxWidthPx);
  }

  static int computeOptimalPageCacheWidth(
    BuildContext context, {
    int maxWidthPx = 1440,
  }) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return computeTargetWidthPx(
      logicalWidth: size.width,
      devicePixelRatio: dpr,
      maxWidthPx: maxWidthPx,
    );
  }

  static int computeThumbnailCacheWidth(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return computeTargetWidthPx(
      logicalWidth: 220,
      devicePixelRatio: dpr,
      minWidthPx: 220,
      maxWidthPx: 640,
    );
  }
}

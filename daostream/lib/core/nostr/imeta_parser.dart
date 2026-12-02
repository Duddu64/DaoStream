import '../../domain/entities/work.dart';
import 'nostr_parsers.dart';

/// Parser e serializer bidirecional de tags `imeta` (NIP-92) para capas e páginas.
abstract final class ImetaParser {
  static MediaAsset? tryParseTag(List<String> tag) {
    if (tag.length < 2 || tag[0] != 'imeta') return null;

    String? url;
    String? mimeType;
    String? sha256;
    int? width;
    int? height;
    String? blurhash;
    final fallbacks = <String>[];

    for (var i = 1; i < tag.length; i++) {
      final entry = tag[i].trim();
      final spaceIdx = entry.indexOf(' ');
      if (spaceIdx <= 0 || spaceIdx >= entry.length - 1) continue;

      final field = entry.substring(0, spaceIdx).trim().toLowerCase();
      final value = entry.substring(spaceIdx + 1).trim();
      if (value.isEmpty) continue;

      switch (field) {
        case 'url':
          url = NostrUrlValidator.sanitizeHttpsUrl(value);
          break;
        case 'm':
          mimeType = value.toLowerCase();
          break;
        case 'x':
          if (isValidHex64(value)) sha256 = value.toLowerCase();
          break;
        case 'dim':
          final parts = value.toLowerCase().split('x');
          if (parts.length == 2) {
            final w = int.tryParse(parts[0]);
            final h = int.tryParse(parts[1]);
            if (w != null && h != null && w > 0 && h > 0) {
              width = w;
              height = h;
            }
          }
          break;
        case 'blurhash':
          blurhash = value;
          break;
        case 'fallback':
          final safeFallback = NostrUrlValidator.sanitizeHttpsUrl(value);
          if (safeFallback != null && !fallbacks.contains(safeFallback)) {
            fallbacks.add(safeFallback);
          }
          break;
      }
    }

    if (url == null) return null;

    return MediaAsset(
      url: url,
      mimeType: mimeType,
      sha256: sha256,
      width: width,
      height: height,
      blurhash: blurhash,
      fallbackUrls: List.unmodifiable(fallbacks),
    );
  }

  static List<String> toTag(MediaAsset asset) {
    final safeUrl = NostrUrlValidator.sanitizeHttpsUrl(asset.url);
    if (safeUrl == null) {
      throw ArgumentError.value(asset.url, 'url', 'URL HTTPS inválida para imeta.');
    }

    return <String>[
      'imeta',
      'url $safeUrl',
      if (asset.mimeType != null && asset.mimeType!.isNotEmpty)
        'm ${asset.mimeType!.toLowerCase()}',
      if (asset.sha256 != null && isValidHex64(asset.sha256))
        'x ${asset.sha256!.toLowerCase()}',
      if (asset.width != null &&
          asset.height != null &&
          asset.width! > 0 &&
          asset.height! > 0)
        'dim ${asset.width}x${asset.height}',
      if (asset.blurhash != null && asset.blurhash!.isNotEmpty)
        'blurhash ${asset.blurhash}',
      for (final fb in asset.fallbackUrls)
        if (NostrUrlValidator.sanitizeHttpsUrl(fb) != null)
          'fallback ${NostrUrlValidator.sanitizeHttpsUrl(fb)}',
    ];
  }
}

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/tag.dart';
import '../../domain/entities/video_post.dart';

/// Mapper bidirecional **NIP-71 (`kind: 21` / `kind: 22`)** para vídeos curtos
/// (Clipes/Reels) e vídeos horizontais (reviews/análises) hospedados no Blossom.
class VideoPostMapper {
  static final RegExp _videoUrlRe = RegExp(
    r'https://[^\s<>"\)\]]+\.(?:mp4|webm|mov)(?:\?[^\s<>"\)\]]*)?',
    caseSensitive: false,
  );

  VideoPostEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    final kind = event.kind;
    if (id == null ||
        createdAt == null ||
        (kind != NostrKinds.video && kind != NostrKinds.shortVideo) ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final tags = event.tags ?? const <List<String>>[];
    String title = '';
    String? videoUrl;
    String mimeType = 'video/mp4';
    String? sha256;
    String? posterUrl;
    int? durationSeconds;
    int? width;
    int? height;
    final fallbacks = <String>[];
    final seenTags = <String>{};
    final extractedTags = <TagEntity>[];
    AddressableCoordinate? workCoordinate;
    String? spoilerWarning;

    for (final tag in tags) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final value = tag.length > 1 ? tag[1].trim() : '';

      if (key == 'title' && value.isNotEmpty) {
        title = value;
      } else if (key == 't' && value.isNotEmpty) {
        final norm = value.toLowerCase();
        if (seenTags.add(norm)) {
          extractedTags.add(TagEntity(id: norm, name: norm));
        }
      } else if (key == 'a' && workCoordinate == null && value.isNotEmpty) {
        final coord = AddressableCoordinate.tryParse(value);
        if (coord != null && coord.kind == NostrKinds.daoStreamWork) {
          workCoordinate = coord;
        }
      } else if (key == 'content-warning' && spoilerWarning == null) {
        spoilerWarning = value.isEmpty ? 'Conteúdo sensível / Spoiler' : value;
      } else if (key == 'thumb' && posterUrl == null) {
        posterUrl = NostrUrlValidator.sanitizeHttpsUrl(value);
      } else if (key == 'imeta') {
        final parsed = _parseVideoImeta(tag);
        if (parsed != null && videoUrl == null) {
          videoUrl = parsed.url;
          mimeType = parsed.mimeType;
          sha256 = parsed.sha256;
          posterUrl ??= parsed.posterUrl;
          durationSeconds ??= parsed.durationSeconds;
          width ??= parsed.width;
          height ??= parsed.height;
          fallbacks.addAll(parsed.fallbacks);
        }
      }
    }

    final content = (event.content ?? '').trim();
    if (videoUrl == null) {
      final match = _videoUrlRe.firstMatch(content);
      if (match != null) {
        videoUrl = NostrUrlValidator.sanitizeHttpsUrl(match.group(0));
      }
    }
    if (videoUrl == null) return null;

    final cleanedDesc = content.replaceAll(videoUrl, '').trim();
    return VideoPostEntity(
      id: id.toLowerCase(),
      kind: kind!,
      authorPubKey: event.pubkey.toLowerCase(),
      title: title.isEmpty ? 'Clipe DaoStream' : title,
      description: cleanedDesc,
      videoUrl: videoUrl,
      mimeType: mimeType,
      sha256: sha256,
      posterUrl: posterUrl,
      durationSeconds: durationSeconds,
      width: width,
      height: height,
      fallbackUrls: List.unmodifiable(fallbacks),
      tags: List.unmodifiable(extractedTags),
      referencedWorkCoordinate: workCoordinate,
      spoilerWarning: spoilerWarning,
      createdAt: createdAt.toUtc(),
    );
  }

  /// Gera tags NIP-71 + NIP-92 (`imeta`) + NIP-31 (`alt`) prontas para publicação.
  List<List<String>> buildPublishTags({
    required String title,
    required String videoUrl,
    required String mimeType,
    String? sha256,
    String? posterUrl,
    int? durationSeconds,
    int? width,
    int? height,
    List<String> fallbackUrls = const [],
    List<String> hashtags = const [],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) {
    final imetaParts = <String>[
      'imeta',
      'url $videoUrl',
      'm ${mimeType.toLowerCase()}',
      if (sha256 != null && isValidHex64(sha256)) 'x ${sha256.toLowerCase()}',
      if (width != null && height != null && width > 0 && height > 0)
        'dim ${width}x$height',
      if (durationSeconds != null && durationSeconds > 0)
        'duration $durationSeconds',
      if (posterUrl != null && NostrUrlValidator.isSafeHttpsUrl(posterUrl))
        'image $posterUrl',
      for (final fb in fallbackUrls)
        if (NostrUrlValidator.isSafeHttpsUrl(fb)) 'fallback $fb',
    ];

    final tags = <List<String>>[
      ['title', title.trim()],
      imetaParts,
      if (posterUrl != null && NostrUrlValidator.isSafeHttpsUrl(posterUrl))
        ['thumb', posterUrl],
      if (referencedWork != null) ['a', referencedWork.toTagValue()],
      if (spoilerWarning != null && spoilerWarning.trim().isNotEmpty)
        ['content-warning', spoilerWarning.trim()],
      ['alt', 'Vídeo DaoStream: ${title.trim()}'],
    ];

    final seen = <String>{};
    for (final raw in hashtags) {
      final norm = raw.trim().toLowerCase().replaceFirst('#', '');
      if (norm.isNotEmpty && seen.add(norm)) {
        tags.add(['t', norm]);
      }
    }
    return tags;
  }

  ({
    String url,
    String mimeType,
    String? sha256,
    String? posterUrl,
    int? durationSeconds,
    int? width,
    int? height,
    List<String> fallbacks,
  })?
  _parseVideoImeta(List<String> tag) {
    String? url;
    String mime = 'video/mp4';
    String? sha;
    String? poster;
    int? duration;
    int? w;
    int? h;
    final fallbacks = <String>[];

    for (var i = 1; i < tag.length; i++) {
      final entry = tag[i].trim();
      final sp = entry.indexOf(' ');
      if (sp <= 0) continue;
      final k = entry.substring(0, sp).trim().toLowerCase();
      final v = entry.substring(sp + 1).trim();
      if (v.isEmpty) continue;

      switch (k) {
        case 'url':
          url ??= NostrUrlValidator.sanitizeHttpsUrl(v);
          break;
        case 'm':
          mime = v.toLowerCase();
          break;
        case 'x':
          if (isValidHex64(v)) sha = v.toLowerCase();
          break;
        case 'image':
          poster ??= NostrUrlValidator.sanitizeHttpsUrl(v);
          break;
        case 'duration':
          final parsed = double.tryParse(v);
          if (parsed != null && parsed > 0) duration = parsed.round();
          break;
        case 'dim':
          final dims = v.toLowerCase().split('x');
          if (dims.length == 2) {
            w = int.tryParse(dims[0]);
            h = int.tryParse(dims[1]);
          }
          break;
        case 'fallback':
          final safe = NostrUrlValidator.sanitizeHttpsUrl(v);
          if (safe != null) fallbacks.add(safe);
          break;
      }
    }

    if (url == null) return null;
    return (
      url: url,
      mimeType: mime,
      sha256: sha,
      posterUrl: poster,
      durationSeconds: duration,
      width: w,
      height: h,
      fallbacks: fallbacks,
    );
  }
}

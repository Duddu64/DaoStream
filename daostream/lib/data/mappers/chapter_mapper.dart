import 'package:dart_nostr/dart_nostr.dart';

import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/nostr/imeta_parser.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';

/// Mapper bidirecional para capítulos (`kind: 35002` — `daostream.chapter.v1`),
/// com suporte transparente a envelopes cifrados (`enc: daostream.aes256gcm.v1`).
class ChapterMapper {
  final CatalogKeyRing? _keyRing;

  ChapterMapper({CatalogKeyRing? keyRing}) : _keyRing = keyRing;

  ChapterEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    if (id == null ||
        createdAt == null ||
        event.kind != NostrKinds.daoStreamChapter ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final rawTags = event.tags ?? const <List<String>>[];
    var effectiveTags = rawTags;
    var effectiveContent = event.content ?? '';

    if (CatalogEnvelopeCrypto.isEncryptedTags(rawTags)) {
      final keyRing = _keyRing;
      if (keyRing == null) return null;
      final dTagPublic = _firstTagValue(rawTags, 'd');
      if (dTagPublic.isEmpty) return null;
      final decrypted = CatalogEnvelopeCrypto.tryDecryptJson(
        envelopeJson: effectiveContent,
        keyRing: keyRing,
        kind: NostrKinds.daoStreamChapter,
        pubKeyHex: event.pubkey,
        dTag: dTagPublic,
      );
      if (decrypted == null) return null;
      final secretTags = _extractDecryptedTags(decrypted['tags']);
      effectiveTags = <List<String>>[...rawTags, ...secretTags];
      effectiveContent = decrypted['content'] is String
          ? decrypted['content'] as String
          : '';
    }

    var dTag = '';
    AddressableCoordinate? workCoordinate;
    String? volume;
    var chapterRaw = '0';
    var title = '';
    var language = 'pt-BR';
    var sourceType = ChapterSourceType.creatorOriginal;
    String? groupName;
    String? groupPubKey;
    String? externalUrl;
    String? spoilerWarning;
    DateTime? publishedAt;
    final externalIds = <ExternalId>[];
    final pages = <MediaAsset>[];

    for (final tag in effectiveTags) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final value = tag.length > 1 ? tag[1].trim() : '';

      switch (key) {
        case 'd':
          if (value.isNotEmpty) dTag = value;
          break;
        case 'a':
          if (workCoordinate == null && value.isNotEmpty) {
            final coord = AddressableCoordinate.tryParse(value);
            if (coord != null && coord.kind == NostrKinds.daoStreamWork) {
              workCoordinate = coord;
            }
          }
          break;
        case 'volume':
          if (value.isNotEmpty) volume = value;
          break;
        case 'chapter':
          if (value.isNotEmpty) chapterRaw = value;
          break;
        case 'title':
          if (value.isNotEmpty) title = value;
          break;
        case 'lang':
          if (value.isNotEmpty) language = value;
          break;
        case 'source':
          sourceType = _parseSourceType(value);
          break;
        case 'group':
          if (value.isNotEmpty) {
            groupName = value;
            if (tag.length > 2 && isValidHex64(tag[2].trim())) {
              groupPubKey = tag[2].trim().toLowerCase();
            }
          }
          break;
        case 'r':
          externalUrl ??= NostrUrlValidator.sanitizeHttpsUrl(value);
          break;
        case 'i':
          final parsedExt = ExternalId.tryParse(value);
          if (parsedExt != null) externalIds.add(parsedExt);
          break;
        case 'imeta':
          final asset = ImetaParser.tryParseTag(tag);
          if (asset != null) pages.add(asset);
          break;
        case 'published_at':
          final sec = int.tryParse(value);
          if (sec != null && sec > 0) {
            publishedAt = DateTime.fromMillisecondsSinceEpoch(
              sec * 1000,
              isUtc: true,
            );
          }
          break;
        case 'content-warning':
          spoilerWarning ??= value.isEmpty ? 'Conteúdo sensível' : value;
          break;
      }
    }

    if (dTag.isEmpty || workCoordinate == null) return null;

    final pubkey = event.pubkey.toLowerCase();
    final coordinate = AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: pubkey,
      identifier: dTag,
    );

    return ChapterEntity(
      id: dTag,
      coordinate: coordinate,
      workCoordinate: workCoordinate,
      publisherPubKey: pubkey,
      volume: volume,
      chapterNumberRaw: chapterRaw,
      chapterNumber: _parseSortableChapterNumber(chapterRaw),
      title: title.isEmpty ? 'Capítulo $chapterRaw' : title,
      language: language,
      sourceType: sourceType,
      groupName: groupName,
      groupPubKey: groupPubKey,
      externalUrl: externalUrl,
      externalIds: List.unmodifiable(externalIds),
      pages: List.unmodifiable(pages),
      releaseNotes: effectiveContent.trim().isEmpty
          ? null
          : effectiveContent.trim(),
      spoilerWarning: spoilerWarning,
      publishedAt: publishedAt ?? createdAt.toUtc(),
    );
  }

  List<List<String>> toTags(ChapterEntity chapter, {String? relayHint}) {
    final sourceWire = switch (chapter.sourceType) {
      ChapterSourceType.creatorOriginal => 'creator_original',
      ChapterSourceType.officialLink => 'official_link',
      ChapterSourceType.communityScanlation => 'community_scanlation',
    };

    return <List<String>>[
      ['d', chapter.id],
      ['schema', DaoStreamSchemas.chapterV1],
      [
        'a',
        chapter.workCoordinate.toTagValue(),
        relayHint ?? '',
        'work',
      ],
      if (chapter.volume != null && chapter.volume!.isNotEmpty)
        ['volume', chapter.volume!],
      ['chapter', chapter.chapterNumberRaw],
      ['title', chapter.title],
      ['lang', chapter.language],
      ['source', sourceWire],
      if (chapter.groupName != null && chapter.groupName!.isNotEmpty)
        [
          'group',
          chapter.groupName!,
          if (chapter.groupPubKey != null) chapter.groupPubKey!,
        ],
      ['published_at', '${chapter.publishedAt.toUtc().millisecondsSinceEpoch ~/ 1000}'],
      if (chapter.externalUrl != null &&
          NostrUrlValidator.isSafeHttpsUrl(chapter.externalUrl))
        ['r', chapter.externalUrl!, 'official'],
      for (final ext in chapter.externalIds) ['i', ext.toTagValue()],
      for (final page in chapter.pages) ImetaParser.toTag(page),
      if (chapter.spoilerWarning != null && chapter.spoilerWarning!.isNotEmpty)
        ['content-warning', chapter.spoilerWarning!],
      [
        'alt',
        'Capítulo ${chapter.chapterNumberRaw} (${chapter.language}) — ${chapter.title}',
      ],
    ];
  }

  String _firstTagValue(List<List<String>> tags, String name) {
    for (final tag in tags) {
      if (tag.length >= 2 && tag[0] == name && tag[1].trim().isNotEmpty) {
        return tag[1].trim();
      }
    }
    return '';
  }

  List<List<String>> _extractDecryptedTags(Object? raw) {
    if (raw is! List) return const <List<String>>[];
    final parsed = <List<String>>[];
    for (final item in raw) {
      if (item is List) {
        parsed.add(item.map((e) => '$e').toList(growable: false));
      }
    }
    return parsed;
  }

  ChapterSourceType _parseSourceType(String raw) {
    switch (raw.toLowerCase()) {
      case 'official_link':
        return ChapterSourceType.officialLink;
      case 'community_scanlation':
        return ChapterSourceType.communityScanlation;
      default:
        return ChapterSourceType.creatorOriginal;
    }
  }

  double _parseSortableChapterNumber(String raw) {
    final direct = double.tryParse(raw.replaceAll(',', '.'));
    if (direct != null) return direct;
    final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(raw);
    if (match != null) {
      return double.tryParse(match.group(1)!) ?? 0.0;
    }
    return 0.0;
  }
}

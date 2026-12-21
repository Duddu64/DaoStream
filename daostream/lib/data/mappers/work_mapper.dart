import 'package:dart_nostr/dart_nostr.dart';

import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/nostr/imeta_parser.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/genre.dart';
import '../../domain/entities/genre_taxonomy.dart';
import '../../domain/entities/work.dart';

/// Mapper bidirecional para obras (`kind: 35001` — `daostream.work.v1`),
/// com suporte transparente a envelopes cifrados (`enc: daostream.aes256gcm.v1`).
class WorkMapper {
  final CatalogKeyRing? _keyRing;

  WorkMapper({CatalogKeyRing? keyRing}) : _keyRing = keyRing;

  WorkEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    if (id == null ||
        createdAt == null ||
        event.kind != NostrKinds.daoStreamWork ||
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
        kind: NostrKinds.daoStreamWork,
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
    var title = 'Desconhecido';
    var summary = '';
    var workType = WorkType.manhua;
    var readingDir = ReadingDirection.vertical;
    var status = WorkStatus.ongoing;
    var contentRating = ContentRating.safe;
    String? originalLang;
    int? releaseYear;
    String? contentWarning;
    MediaAsset? coverAsset;
    String? fallbackImageUrl;

    final altTitles = <AltTitle>[];
    final authors = <CreatorCredit>[];
    final artists = <CreatorCredit>[];
    final seenGenres = <String>{};
    final genres = <GenreEntity>[];
    final seenFreeTags = <String>{};
    final freeTags = <String>[];
    final externalIds = <ExternalId>[];
    final officialLinks = <String>[];

    for (final tag in effectiveTags) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final value = tag.length > 1 ? tag[1].trim() : '';

      switch (key) {
        case 'd':
          if (value.isNotEmpty) dTag = value;
          break;
        case 'title':
          if (value.isNotEmpty) title = value;
          break;
        case 'alt-title':
          if (value.isNotEmpty) {
            final lang = tag.length > 2 && tag[2].trim().isNotEmpty
                ? tag[2].trim()
                : null;
            altTitles.add(AltTitle(title: value, language: lang));
          }
          break;
        case 'work-type':
          workType = _parseWorkType(value);
          break;
        case 'reading-dir':
          readingDir = _parseReadingDirection(value);
          break;
        case 'status':
          status = _parseStatus(value);
          break;
        case 'rating-content':
          contentRating = _parseContentRating(value);
          break;
        case 'lang':
          if (value.isNotEmpty) originalLang = value;
          break;
        case 'year':
          final parsed = int.tryParse(value);
          if (parsed != null && parsed >= 1900 && parsed <= 2100) {
            releaseYear = parsed;
          }
          break;
        case 'author':
          if (value.isNotEmpty) {
            final pk = tag.length > 2 && isValidHex64(tag[2].trim())
                ? tag[2].trim().toLowerCase()
                : null;
            authors.add(CreatorCredit(name: value, pubkey: pk));
          }
          break;
        case 'artist':
          if (value.isNotEmpty) {
            final pk = tag.length > 2 && isValidHex64(tag[2].trim())
                ? tag[2].trim().toLowerCase()
                : null;
            artists.add(CreatorCredit(name: value, pubkey: pk));
          }
          break;
        case 'summary':
          if (value.isNotEmpty) summary = value;
          break;
        case 'imeta':
          coverAsset ??= ImetaParser.tryParseTag(tag);
          break;
        case 'image':
          fallbackImageUrl ??= NostrUrlValidator.sanitizeHttpsUrl(value);
          break;
        case 't':
          if (value.isNotEmpty) {
            final canonical = GenreTaxonomy.toCanonicalGenre(value);
            if (canonical != null) {
              if (seenGenres.add(canonical.id)) genres.add(canonical);
            } else {
              final free = value.toLowerCase();
              if (seenFreeTags.add(free)) freeTags.add(free);
            }
          }
          break;
        case 'i':
          final ext = ExternalId.tryParse(value);
          if (ext != null && !externalIds.contains(ext)) externalIds.add(ext);
          break;
        case 'r':
          final safeLink = NostrUrlValidator.sanitizeHttpsUrl(value);
          if (safeLink != null && !officialLinks.contains(safeLink)) {
            officialLinks.add(safeLink);
          }
          break;
        case 'content-warning':
          contentWarning ??= value.isEmpty ? 'Conteúdo sensível' : value;
          if (contentRating == ContentRating.safe) {
            contentRating = ContentRating.nsfw;
          }
          break;
      }
    }

    if (dTag.isEmpty) return null;

    coverAsset ??= fallbackImageUrl != null
        ? MediaAsset(url: fallbackImageUrl)
        : null;

    final pubkey = event.pubkey.toLowerCase();
    final coordinate = AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: pubkey,
      identifier: dTag,
    );

    return WorkEntity(
      id: dTag,
      coordinate: coordinate,
      creatorPubKey: pubkey,
      title: title,
      altTitles: List.unmodifiable(altTitles),
      workType: workType,
      readingDirection: readingDir,
      status: status,
      contentRating: contentRating,
      originalLanguage: originalLang,
      releaseYear: releaseYear,
      authors: List.unmodifiable(authors),
      artists: List.unmodifiable(artists),
      summary: summary.isEmpty ? effectiveContent : summary,
      extendedSynopsis: effectiveContent,
      cover: coverAsset,
      genres: List.unmodifiable(genres),
      freeTags: List.unmodifiable(freeTags),
      externalIds: List.unmodifiable(externalIds),
      officialLinks: List.unmodifiable(officialLinks),
      contentWarning: contentWarning,
      updatedAt: createdAt.toUtc(),
    );
  }

  /// Gera as tags canônicas `daostream.work.v1` incluindo `alt` (NIP-31).
  List<List<String>> toTags(WorkEntity work) {
    final tags = <List<String>>[
      ['d', work.id],
      ['schema', DaoStreamSchemas.workV1],
      ['title', work.title],
      for (final alt in work.altTitles)
        ['alt-title', alt.title, if (alt.language != null) alt.language!],
      ['work-type', work.workType.name],
      ['reading-dir', work.readingDirection.name],
      ['status', work.status.name],
      if (work.contentRating != ContentRating.safe)
        ['rating-content', work.contentRating.name],
      if (work.originalLanguage != null && work.originalLanguage!.isNotEmpty)
        ['lang', work.originalLanguage!],
      if (work.releaseYear != null) ['year', '${work.releaseYear}'],
      for (final author in work.authors)
        ['author', author.name, if (author.pubkey != null) author.pubkey!],
      for (final artist in work.artists)
        ['artist', artist.name, if (artist.pubkey != null) artist.pubkey!],
      if (work.summary.isNotEmpty) ['summary', work.summary],
      if (work.cover != null) ...[
        ['image', work.cover!.url],
        ImetaParser.toTag(work.cover!),
      ],
      for (final genre in work.genres) ['t', genre.id],
      for (final freeTag in work.freeTags) ['t', freeTag.toLowerCase()],
      for (final ext in work.externalIds) ['i', ext.toTagValue()],
      for (final link in work.officialLinks)
        if (NostrUrlValidator.isSafeHttpsUrl(link)) ['r', link, 'official'],
      if (work.contentWarning != null && work.contentWarning!.isNotEmpty)
        ['content-warning', work.contentWarning!],
      [
        'alt',
        '${work.workType.name.toUpperCase()}: ${work.title} (${work.status.name}) — Catálogo DaoStream',
      ],
    ];
    return tags;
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

  WorkType _parseWorkType(String raw) {
    switch (raw.toLowerCase()) {
      case 'manga':
        return WorkType.manga;
      case 'manhwa':
        return WorkType.manhwa;
      case 'webtoon':
        return WorkType.webtoon;
      case 'oneshot':
        return WorkType.oneshot;
      default:
        return WorkType.manhua;
    }
  }

  ReadingDirection _parseReadingDirection(String raw) {
    switch (raw.toLowerCase()) {
      case 'rtl':
        return ReadingDirection.rtl;
      case 'ltr':
        return ReadingDirection.ltr;
      default:
        return ReadingDirection.vertical;
    }
  }

  WorkStatus _parseStatus(String raw) {
    switch (raw.toLowerCase()) {
      case 'completed':
        return WorkStatus.completed;
      case 'hiatus':
        return WorkStatus.hiatus;
      case 'cancelled':
        return WorkStatus.cancelled;
      default:
        return WorkStatus.ongoing;
    }
  }

  ContentRating _parseContentRating(String raw) {
    switch (raw.toLowerCase()) {
      case 'suggestive':
        return ContentRating.suggestive;
      case 'nsfw':
      case 'erotica':
        return ContentRating.nsfw;
      default:
        return ContentRating.safe;
    }
  }
}

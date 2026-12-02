import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/book.dart';
import '../../domain/entities/genre.dart';

class ManhuaMapper {
  static const Set<String> _validStatuses = <String>{
    'ongoing',
    'completed',
    'hiatus',
    'cancelled',
  };

  ManhuaEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    if (id == null ||
        createdAt == null ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    var title = 'Desconhecido';
    var description = '';
    var coverUrl = '';
    var status = 'ongoing';
    var identifier = '';

    final seenGenres = <String>{};
    final extractedGenres = <GenreEntity>[];

    final tags = event.tags ?? const <List<String>>[];
    for (final tagList in tags) {
      if (tagList.isEmpty) continue;

      final key = tagList[0];
      final value = tagList.length > 1 ? tagList[1].trim() : '';
      if (value.isEmpty) continue;

      switch (key) {
        case 'd':
          identifier = value;
          break;
        case 'title':
          title = value;
          break;
        case 'summary':
          description = value;
          break;
        case 'image':
          final safeUrl = NostrUrlValidator.sanitizeHttpsUrl(value);
          if (safeUrl != null) {
            coverUrl = safeUrl;
          }
          break;
        case 'status':
          final normalizedStatus = value.toLowerCase();
          if (_validStatuses.contains(normalizedStatus)) {
            status = normalizedStatus;
          }
          break;
        case 't':
          final normalizedGenre = value.toLowerCase();
          if (seenGenres.add(normalizedGenre)) {
            extractedGenres.add(
              GenreEntity(id: normalizedGenre, name: normalizedGenre),
            );
          }
          break;
      }
    }

    final pubkey = event.pubkey.toLowerCase();
    final kind = event.kind ?? NostrKinds.daoStreamWork;
    final coordinate = identifier.isNotEmpty && kind >= 30000 && kind < 40000
        ? AddressableCoordinate(
            kind: kind,
            pubkey: pubkey,
            identifier: identifier,
          )
        : null;

    return ManhuaEntity(
      id: identifier.isNotEmpty ? identifier : id.toLowerCase(),
      coordinate: coordinate,
      creatorPubKey: pubkey,
      title: title,
      description: description.isEmpty ? (event.content ?? '') : description,
      coverUrl: coverUrl,
      status: status,
      updatedAt: createdAt.toUtc(),
      genres: List.unmodifiable(extractedGenres),
    );
  }

  ManhuaEntity fromNostrEvent(NostrEvent event) {
    final mapped = tryFromNostrEvent(event);
    if (mapped == null) {
      throw const FormatException('NostrEvent inválido para ManhuaEntity.');
    }
    return mapped;
  }
}

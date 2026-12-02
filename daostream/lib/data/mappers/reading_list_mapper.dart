import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/work.dart';

/// Mapper NIP-51 Bookmark Sets (`kind: 30003`) para listas de leitura.
class ReadingListMapper {
  ReadingListEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final createdAt = event.createdAt;
    if (id == null ||
        createdAt == null ||
        event.kind != NostrKinds.bookmarkSet ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    var dTag = '';
    var title = '';
    var description = '';
    final workCoords = <AddressableCoordinate>[];
    final externalIds = <ExternalId>[];

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final value = tag.length > 1 ? tag[1].trim() : '';
      if (value.isEmpty) continue;

      switch (key) {
        case 'd':
          dTag = value;
          break;
        case 'title':
          title = value;
          break;
        case 'description':
          description = value;
          break;
        case 'a':
          final coord = AddressableCoordinate.tryParse(value);
          if (coord != null &&
              coord.kind == NostrKinds.daoStreamWork &&
              !workCoords.contains(coord)) {
            workCoords.add(coord);
          }
          break;
        case 'i':
          final ext = ExternalId.tryParse(value);
          if (ext != null && !externalIds.contains(ext)) {
            externalIds.add(ext);
          }
          break;
      }
    }

    if (dTag.isEmpty) return null;

    final category = ReadingListCategory.fromDTag(dTag);
    final pubkey = event.pubkey.toLowerCase();

    return ReadingListEntity(
      id: id.toLowerCase(),
      coordinate: AddressableCoordinate(
        kind: NostrKinds.bookmarkSet,
        pubkey: pubkey,
        identifier: dTag,
      ),
      ownerPubKey: pubkey,
      dTag: dTag,
      category: category,
      title: title.isEmpty ? category.defaultTitle : title,
      description: description,
      workCoordinates: List.unmodifiable(workCoords),
      externalIds: List.unmodifiable(externalIds),
      updatedAt: createdAt.toUtc(),
    );
  }

  List<List<String>> toTags(ReadingListEntity list, {String? relayHint}) {
    return <List<String>>[
      ['d', list.dTag],
      ['title', list.title],
      if (list.description.isNotEmpty) ['description', list.description],
      for (final work in list.workCoordinates)
        ['a', work.toTagValue(), ?relayHint],
      for (final ext in list.externalIds) ['i', ext.toTagValue()],
    ];
  }
}

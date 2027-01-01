import 'dart:convert';

import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/genre.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/reading_progress.dart';
import '../../domain/entities/work.dart';
import 'cache_persistence.dart';

class LibrarySnapshotData {
  final Map<ReadingListCategory, List<WorkEntity>> worksByCategory;
  final Map<String, ReadingProgressEntity> progressByWorkKey;

  const LibrarySnapshotData({
    this.worksByCategory = const {},
    this.progressByWorkKey = const {},
  });
}

/// Persistência local offline-first da Biblioteca e Progresso de Leitura.
///
/// Garante que listas e progresso sobrevivam entre reinicializações do app
/// (inclusive para usuários anônimos ou offline) enquanto sincronizam com
/// NIP-51 (`kind: 30003`) e NIP-78 (`kind: 30078` NIP-44) quando autenticados.
class LibraryLocalStore {
  final ICachePersistence _persistence;

  LibraryLocalStore({ICachePersistence? persistence})
    : _persistence =
          persistence ??
          createDefaultCachePersistence(fileName: 'daostream_library_v1.json');

  Future<LibrarySnapshotData> load() async {
    try {
      final raw = await _persistence.readSnapshot();
      if (raw == null || raw.trim().isEmpty) return const LibrarySnapshotData();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const LibrarySnapshotData();
      return snapshotFromJson(decoded);
    } catch (_) {
      return const LibrarySnapshotData();
    }
  }

  /// Desserializa um mapa JSON de listas + progresso da biblioteca.
  static LibrarySnapshotData snapshotFromJson(Map<String, dynamic> decoded) {
    final worksByCategory = <ReadingListCategory, List<WorkEntity>>{};
    final rawLists = decoded['lists'];
    if (rawLists is Map) {
      for (final entry in rawLists.entries) {
        final cat = _categoryByName(entry.key.toString());
        if (cat == null || entry.value is! List) continue;
        final works = <WorkEntity>[];
        for (final item in entry.value as List) {
          if (item is Map<String, dynamic>) {
            final work = _workFromJson(item);
            if (work != null &&
                !works.any((w) => w.coordinate == work.coordinate)) {
              works.add(work);
            }
          }
        }
        if (works.isNotEmpty) {
          worksByCategory[cat] = List.unmodifiable(works);
        }
      }
    }

    final progressByWorkKey = <String, ReadingProgressEntity>{};
    final rawProgress = decoded['progress'];
    if (rawProgress is Map) {
      for (final entry in rawProgress.entries) {
        if (entry.value is! Map<String, dynamic>) continue;
        final progress = ReadingProgressEntity.tryFromPayloadJson(
          entry.value as Map<String, dynamic>,
        );
        if (progress != null) {
          progressByWorkKey[progress.workCoordinate.toTagValue()] = progress;
        }
      }
    }

    return LibrarySnapshotData(
      worksByCategory: Map.unmodifiable(worksByCategory),
      progressByWorkKey: Map.unmodifiable(progressByWorkKey),
    );
  }

  /// Serializa listas + progresso da biblioteca para JSON portátil.
  static Map<String, dynamic> snapshotToJson(LibrarySnapshotData snapshot) =>
      <String, dynamic>{
        'v': 1,
        'lists': <String, dynamic>{
          for (final entry in snapshot.worksByCategory.entries)
            entry.key.name: entry.value.map(_workToJson).toList(growable: false),
        },
        'progress': <String, dynamic>{
          for (final entry in snapshot.progressByWorkKey.entries)
            entry.key: entry.value.toPayloadJson(),
        },
      };

  Future<void> save(LibrarySnapshotData snapshot) async {
    try {
      await _persistence.writeSnapshot(jsonEncode(snapshotToJson(snapshot)));
    } catch (_) {
      // Falha silenciosa em ambientes restritos; estado permanece em memória.
    }
  }

  Future<void> clear() => _persistence.deleteSnapshot();

  static ReadingListCategory? _categoryByName(String name) {
    for (final cat in ReadingListCategory.values) {
      if (cat.name == name) return cat;
    }
    return null;
  }

  static Map<String, dynamic> _workToJson(WorkEntity work) => <String, dynamic>{
    'id': work.id,
    'coordinate': work.coordinate.toTagValue(),
    'creatorPubKey': work.creatorPubKey,
    'title': work.title,
    'altTitles': work.altTitles
        .map(
          (a) => <String, dynamic>{
            'title': a.title,
            'language': ?a.language,
          },
        )
        .toList(growable: false),
    'workType': work.workType.name,
    'readingDirection': work.readingDirection.name,
    'status': work.status.name,
    'contentRating': work.contentRating.name,
    'originalLanguage': ?work.originalLanguage,
    'releaseYear': ?work.releaseYear,
    'summary': work.summary,
    'extendedSynopsis': work.extendedSynopsis,
    if (work.cover != null)
      'cover': <String, dynamic>{
        'url': work.cover!.url,
        'mimeType': ?work.cover!.mimeType,
        'sha256': ?work.cover!.sha256,
        'width': ?work.cover!.width,
        'height': ?work.cover!.height,
        'blurhash': ?work.cover!.blurhash,
        'fallbackUrls': work.cover!.fallbackUrls,
      },
    'genres': work.genres
        .map((g) => <String, String>{'id': g.id, 'name': g.name})
        .toList(growable: false),
    'freeTags': work.freeTags,
    'externalIds': work.externalIds
        .map((e) => e.toTagValue())
        .toList(growable: false),
    'officialLinks': work.officialLinks,
    'contentWarning': ?work.contentWarning,
    'updatedAt': work.updatedAt.toUtc().toIso8601String(),
  };

  static WorkEntity? _workFromJson(Map<String, dynamic> json) {
    final coordRaw = json['coordinate'];
    if (coordRaw is! String) return null;
    final coord = AddressableCoordinate.tryParse(coordRaw);
    if (coord == null) return null;

    T enumFrom<T extends Enum>(List<T> values, Object? raw, T fallback) {
      if (raw is String) {
        for (final v in values) {
          if (v.name == raw) return v;
        }
      }
      return fallback;
    }

    MediaAsset? cover;
    final rawCover = json['cover'];
    if (rawCover is Map && rawCover['url'] is String) {
      cover = MediaAsset(
        url: rawCover['url'] as String,
        mimeType: rawCover['mimeType'] as String?,
        sha256: rawCover['sha256'] as String?,
        width: (rawCover['width'] as num?)?.toInt(),
        height: (rawCover['height'] as num?)?.toInt(),
        blurhash: rawCover['blurhash'] as String?,
        fallbackUrls: rawCover['fallbackUrls'] is List
            ? (rawCover['fallbackUrls'] as List)
                  .whereType<String>()
                  .toList(growable: false)
            : const [],
      );
    }

    final altTitles = <AltTitle>[];
    if (json['altTitles'] is List) {
      for (final item in json['altTitles'] as List) {
        if (item is Map && item['title'] is String) {
          altTitles.add(
            AltTitle(
              title: item['title'] as String,
              language: item['language'] as String?,
            ),
          );
        }
      }
    }

    final genres = <GenreEntity>[];
    if (json['genres'] is List) {
      for (final item in json['genres'] as List) {
        if (item is Map && item['id'] is String && item['name'] is String) {
          genres.add(
            GenreEntity(
              id: item['id'] as String,
              name: item['name'] as String,
            ),
          );
        }
      }
    }

    final externalIds = json['externalIds'] is List
        ? (json['externalIds'] as List)
              .whereType<String>()
              .map(ExternalId.tryParse)
              .whereType<ExternalId>()
              .toList(growable: false)
        : const <ExternalId>[];

    return WorkEntity(
      id: (json['id'] as String?) ?? coord.identifier,
      coordinate: coord,
      creatorPubKey: (json['creatorPubKey'] as String?) ?? coord.pubkey,
      title: (json['title'] as String?) ?? coord.identifier,
      altTitles: List.unmodifiable(altTitles),
      workType: enumFrom(WorkType.values, json['workType'], WorkType.manhua),
      readingDirection: enumFrom(
        ReadingDirection.values,
        json['readingDirection'],
        ReadingDirection.vertical,
      ),
      status: enumFrom(WorkStatus.values, json['status'], WorkStatus.ongoing),
      contentRating: enumFrom(
        ContentRating.values,
        json['contentRating'],
        ContentRating.safe,
      ),
      originalLanguage: json['originalLanguage'] as String?,
      releaseYear: (json['releaseYear'] as num?)?.toInt(),
      summary: (json['summary'] as String?) ?? '',
      extendedSynopsis: (json['extendedSynopsis'] as String?) ?? '',
      cover: cover,
      genres: List.unmodifiable(genres),
      freeTags: json['freeTags'] is List
          ? (json['freeTags'] as List)
                .whereType<String>()
                .toList(growable: false)
          : const [],
      externalIds: List.unmodifiable(externalIds),
      officialLinks: json['officialLinks'] is List
          ? (json['officialLinks'] as List)
                .whereType<String>()
                .toList(growable: false)
          : const [],
      contentWarning: json['contentWarning'] as String?,
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

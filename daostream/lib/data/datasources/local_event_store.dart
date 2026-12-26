import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/chapter_comment.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/relay_status.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/entities/work.dart';
import '../mappers/chapter_comment_mapper.dart';
import '../mappers/chapter_mapper.dart';
import '../mappers/moderation_mapper.dart';
import '../mappers/profile_mapper.dart';
import '../mappers/reading_list_mapper.dart';
import '../mappers/relay_list_mapper.dart';
import '../mappers/review_mapper.dart';
import '../mappers/work_mapper.dart';

/// Contrato de armazenamento local offline-first de eventos NOSTR.
///
/// Projetado para permitir substituição transparente por Drift/SQLite (FTS5)
/// mantendo a mesma semântica de reconciliação NIP-01 e NIP-09.
abstract interface class ILocalEventStore {
  bool upsertEvent(NostrEvent event);

  UserProfileEntity? getProfile(String pubkey);
  List<UserProfileEntity> searchProfiles(String query, {int limit = 25});
  RelayListEntity? getRelayList(String pubkey);
  MuteListEntity? getMuteList(String pubkey);

  WorkEntity? getWork(AddressableCoordinate coordinate);
  List<WorkEntity> searchWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  });

  List<ChapterEntity> getChaptersForWork(
    AddressableCoordinate workCoordinate, {
    String? language,
  });

  List<ReviewEntity> getReviewsForWork(AddressableCoordinate workCoordinate);
  ({double average, int count}) getWorkRatingSummary(
    AddressableCoordinate workCoordinate,
  );

  List<ChapterCommentEntity> getCommentsForAddress(
    AddressableCoordinate rootAddress,
  );

  List<ReadingListEntity> getReadingLists(String ownerPubKey);

  DateTime? getLastSeen(String cursorKey);
  void setLastSeen(String cursorKey, DateTime timestamp);

  String exportSnapshotJson();
  int importSnapshotJson(String rawJson);
  /// Reprojeta obras (`35001`) e capítulos (`35002`) já persistidos localmente
  /// (ex.: após carregar chaves `AES-256-GCM` do Gateway para envelopes cifrados).
  int reindexCatalogEvents();

  /// Versão assíncrona em lotes para não bloquear a UI thread ao destravar catálogos cifrados.
  Future<int> reindexCatalogEventsChunked({int chunkSize = 20});
  void clear();
}

/// Extensão de [ILocalEventStore] com ciclo de vida gerenciado (hidratação,
/// flush/checkpoint, inspeção de tamanho em disco e limpeza completa).
abstract interface class IManagedLocalEventStore implements ILocalEventStore {
  String get storageEngineLabel;
  bool get isHydrated;

  Future<int> hydrate();
  Future<void> flushNow();
  Future<int> persistedSizeBytes();
  Future<void> clearAll();
  void dispose();
}

/// Implementação indexada em memória com reconciliação completa NIP-01/NIP-09,
/// busca normalizada por relevância e exportação/importação JSON para cache em disco.
class IndexedLocalEventStore implements ILocalEventStore {
  final ProfileMapper _profileMapper;
  final WorkMapper _workMapper;
  final ChapterMapper _chapterMapper;
  final ReviewMapper _reviewMapper;
  final ReadingListMapper _readingListMapper;
  final ChapterCommentMapper _commentMapper;
  final RelayListMapper _relayListMapper;
  final ModerationMapper _moderationMapper;

  final Map<String, NostrEvent> _eventsById = <String, NostrEvent>{};
  final Map<String, String> _replaceableKeyToId = <String, String>{};
  final Map<String, String> _addressableKeyToId = <String, String>{};

  // NIP-09: deleções indexadas por autor para impedir deleção forjada por terceiros.
  final Map<String, Set<String>> _deletedIdsByAuthor = <String, Set<String>>{};
  final Map<String, DateTime> _deletedCoordTimestamp = <String, DateTime>{};

  // Projeções materializadas de domínio para leitura O(1)/rápida.
  final Map<String, UserProfileEntity> _profiles = <String, UserProfileEntity>{};
  final Map<String, RelayListEntity> _relayLists = <String, RelayListEntity>{};
  final Map<String, MuteListEntity> _muteLists = <String, MuteListEntity>{};
  final Map<String, WorkEntity> _works = <String, WorkEntity>{};
  final Map<String, ChapterEntity> _chapters = <String, ChapterEntity>{};
  final Map<String, ReviewEntity> _reviews = <String, ReviewEntity>{};
  final Map<String, ReadingListEntity> _readingLists =
      <String, ReadingListEntity>{};
  final Map<String, ChapterCommentEntity> _comments =
      <String, ChapterCommentEntity>{};

  final Map<String, DateTime> _lastSeenByCursor = <String, DateTime>{};

  IndexedLocalEventStore({
    ProfileMapper? profileMapper,
    WorkMapper? workMapper,
    ChapterMapper? chapterMapper,
    ReviewMapper? reviewMapper,
    ReadingListMapper? readingListMapper,
    ChapterCommentMapper? commentMapper,
    RelayListMapper? relayListMapper,
    ModerationMapper? moderationMapper,
  }) : _profileMapper = profileMapper ?? ProfileMapper(),
       _workMapper = workMapper ?? WorkMapper(),
       _chapterMapper = chapterMapper ?? ChapterMapper(),
       _reviewMapper = reviewMapper ?? ReviewMapper(),
       _readingListMapper = readingListMapper ?? ReadingListMapper(),
       _commentMapper = commentMapper ?? ChapterCommentMapper(),
       _relayListMapper = relayListMapper ?? RelayListMapper(),
       _moderationMapper = moderationMapper ?? ModerationMapper();

  @override
  bool upsertEvent(NostrEvent event) {
    final id = event.id?.toLowerCase();
    final kind = event.kind;
    final createdAt = event.createdAt?.toUtc();
    final pubkey = event.pubkey.toLowerCase();

    if (id == null || kind == null || createdAt == null) return false;

    // 1. Reconciliação de evento de deleção NIP-09 (`kind: 5`).
    if (kind == NostrKinds.eventDeletion) {
      final deletion = _moderationMapper.tryParseDeletion(event);
      if (deletion == null) return false;
      _applyDeletion(deletion);
      _eventsById[id] = event;
      return true;
    }

    // 2. Ignorar evento já marcado como deletado pelo mesmo autor.
    if (_deletedIdsByAuthor[pubkey]?.contains(id) ?? false) {
      return false;
    }

    if (_eventsById.containsKey(id)) return false;

    // 3. Resolução NIP-01 para eventos Replaceable (0, 3, 10000..19999).
    if (_isReplaceable(kind)) {
      final key = '$kind:$pubkey';
      final existingId = _replaceableKeyToId[key];
      if (existingId != null) {
        final existing = _eventsById[existingId];
        if (existing != null && !_shouldReplace(existing, event)) {
          return false;
        }
        _removeEventById(existingId);
      }
      _replaceableKeyToId[key] = id;
    }

    // 4. Resolução NIP-01 para eventos Addressable (30000..39999).
    if (_isAddressable(kind)) {
      final dTag = _extractDTag(event);
      if (dTag == null) return false;
      final coordKey = '$kind:$pubkey:$dTag';

      final deletedAt = _deletedCoordTimestamp[coordKey];
      if (deletedAt != null && !createdAt.isAfter(deletedAt)) {
        return false;
      }

      final existingId = _addressableKeyToId[coordKey];
      if (existingId != null) {
        final existing = _eventsById[existingId];
        if (existing != null && !_shouldReplace(existing, event)) {
          return false;
        }
        _removeEventById(existingId);
      }
      _addressableKeyToId[coordKey] = id;
    }

    _eventsById[id] = event;
    _projectEvent(event);
    return true;
  }

  void _applyDeletion(DeletionRequestEntity deletion) {
    final author = deletion.authorPubKey;
    final deletedSet = _deletedIdsByAuthor.putIfAbsent(author, () => <String>{});

    for (final targetId in deletion.targetEventIds) {
      deletedSet.add(targetId);
      final existing = _eventsById[targetId];
      // Regra crítica NIP-09: somente o autor original pode deletar seu evento.
      if (existing != null && existing.pubkey.toLowerCase() == author) {
        _removeEventById(targetId);
      }
    }

    for (final coord in deletion.targetCoordinates) {
      if (coord.pubkey.toLowerCase() != author) continue;
      final coordKey = coord.toTagValue();
      final prev = _deletedCoordTimestamp[coordKey];
      if (prev == null || deletion.createdAt.isAfter(prev)) {
        _deletedCoordTimestamp[coordKey] = deletion.createdAt;
      }

      final existingId = _addressableKeyToId[coordKey];
      if (existingId != null) {
        final existing = _eventsById[existingId];
        if (existing != null &&
            existing.pubkey.toLowerCase() == author &&
            existing.createdAt != null &&
            !existing.createdAt!.toUtc().isAfter(deletion.createdAt)) {
          _removeEventById(existingId);
        }
      }
    }
  }

  void _removeEventById(String id) {
    final removed = _eventsById.remove(id);
    if (removed == null) return;

    final kind = removed.kind;
    final pubkey = removed.pubkey.toLowerCase();
    if (kind == null) return;

    if (_isReplaceable(kind)) {
      final key = '$kind:$pubkey';
      if (_replaceableKeyToId[key] == id) {
        _replaceableKeyToId.remove(key);
      }
    }

    if (_isAddressable(kind)) {
      final dTag = _extractDTag(removed);
      if (dTag != null) {
        final coordKey = '$kind:$pubkey:$dTag';
        if (_addressableKeyToId[coordKey] == id) {
          _addressableKeyToId.remove(coordKey);
        }
        _works.remove(coordKey);
        _chapters.remove(coordKey);
        _reviews.remove(coordKey);
        _readingLists.remove(coordKey);
      }
    }

    switch (kind) {
      case NostrKinds.metadata:
        _profiles.remove(pubkey);
        break;
      case NostrKinds.relayList:
        _relayLists.remove(pubkey);
        break;
      case NostrKinds.muteList:
        _muteLists.remove(pubkey);
        break;
      case NostrKinds.comment:
        _comments.remove(id);
        break;
    }
  }

  void _projectEvent(NostrEvent event) {
    switch (event.kind) {
      case NostrKinds.metadata:
        final profile = _profileMapper.tryFromNostrEvent(event);
        if (profile != null) _profiles[profile.pubKey] = profile;
        break;
      case NostrKinds.relayList:
        final relayList = _relayListMapper.tryFromNostrEvent(event);
        if (relayList != null) _relayLists[relayList.ownerPubKey] = relayList;
        break;
      case NostrKinds.muteList:
        final muteList = _moderationMapper.tryParseMuteList(event);
        if (muteList != null) _muteLists[muteList.ownerPubKey] = muteList;
        break;
      case NostrKinds.daoStreamWork:
        final work = _workMapper.tryFromNostrEvent(event);
        if (work != null) _works[work.canonicalKey] = work;
        break;
      case NostrKinds.daoStreamChapter:
        final chapter = _chapterMapper.tryFromNostrEvent(event);
        if (chapter != null) {
          _chapters[chapter.coordinate.toTagValue()] = chapter;
        }
        break;
      case NostrKinds.daoStreamReview:
        final review = _reviewMapper.tryFromNostrEvent(event);
        if (review != null) {
          _reviews[review.coordinate.toTagValue()] = review;
        }
        break;
      case NostrKinds.bookmarkSet:
        final list = _readingListMapper.tryFromNostrEvent(event);
        if (list != null) {
          _readingLists[list.coordinate.toTagValue()] = list;
        }
        break;
      case NostrKinds.comment:
        final comment = _commentMapper.tryFromNostrEvent(event);
        if (comment != null) _comments[comment.id] = comment;
        break;
    }
  }

  bool _isReplaceable(int kind) =>
      kind == NostrKinds.metadata ||
      kind == NostrKinds.followList ||
      (kind >= 10000 && kind < 20000);

  bool _isAddressable(int kind) => kind >= 30000 && kind < 40000;

  /// NIP-01: evento mais recente vence; em empate de `created_at`, vence o menor `id` lexical.
  bool _shouldReplace(NostrEvent existing, NostrEvent incoming) {
    final existingTime = existing.createdAt?.toUtc().millisecondsSinceEpoch ?? 0;
    final incomingTime = incoming.createdAt?.toUtc().millisecondsSinceEpoch ?? 0;
    if (incomingTime != existingTime) {
      return incomingTime > existingTime;
    }
    return (incoming.id ?? '').toLowerCase().compareTo(
          (existing.id ?? '').toLowerCase(),
        ) <
        0;
  }

  String? _extractDTag(NostrEvent event) {
    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length >= 2 && tag[0] == 'd' && tag[1].trim().isNotEmpty) {
        return tag[1].trim();
      }
    }
    return null;
  }

  @override
  UserProfileEntity? getProfile(String pubkey) =>
      _profiles[pubkey.toLowerCase()];

  @override
  List<UserProfileEntity> searchProfiles(String query, {int limit = 25}) {
    final q = query.trim().toLowerCase();
    final matched = <UserProfileEntity>[];
    for (final profile in _profiles.values) {
      if (q.isEmpty || _profileMatchesQuery(profile, q)) {
        matched.add(profile);
      }
    }
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    matched.sort(
      (a, b) => (b.updatedAt ?? epoch).compareTo(a.updatedAt ?? epoch),
    );
    return matched.take(limit).toList(growable: false);
  }

  bool _profileMatchesQuery(UserProfileEntity p, String q) {
    if (p.pubKey.toLowerCase().contains(q)) return true;
    if ((p.displayName ?? '').toLowerCase().contains(q)) return true;
    if (p.name.toLowerCase().contains(q)) return true;
    if ((p.nip05 ?? '').toLowerCase().contains(q)) return true;
    if ((p.about ?? '').toLowerCase().contains(q)) return true;
    return false;
  }

  @override
  RelayListEntity? getRelayList(String pubkey) =>
      _relayLists[pubkey.toLowerCase()];

  @override
  MuteListEntity? getMuteList(String pubkey) =>
      _muteLists[pubkey.toLowerCase()];

  @override
  WorkEntity? getWork(AddressableCoordinate coordinate) =>
      _works[coordinate.toTagValue()];

  @override
  List<WorkEntity> searchWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) {
    final normalizedQuery = _normalizeSearchText(query ?? '');
    final tokens = normalizedQuery
        .split(' ')
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    final normalizedGenre = genreSlug?.trim().toLowerCase();

    final scored = <({WorkEntity work, int score})>[];

    for (final work in _works.values) {
      if (!includeNsfw && work.contentRating == ContentRating.nsfw) continue;
      if (workType != null && work.workType != workType) continue;
      if (status != null && work.status != status) continue;
      if (normalizedGenre != null &&
          normalizedGenre.isNotEmpty &&
          !work.genres.any((g) => g.id == normalizedGenre)) {
        continue;
      }

      if (tokens.isEmpty) {
        scored.add((work: work, score: 0));
        continue;
      }

      final titleNorm = _normalizeSearchText(work.title);
      final altNorm = work.altTitles
          .map((a) => _normalizeSearchText(a.title))
          .join(' ');
      final creatorsNorm = [
        ...work.authors.map((a) => a.name),
        ...work.artists.map((a) => a.name),
      ].map(_normalizeSearchText).join(' ');
      final bodyNorm = _normalizeSearchText(
        '${work.summary} ${work.genres.map((g) => '${g.id} ${g.name}').join(' ')} ${work.freeTags.join(' ')} ${work.externalIds.map((e) => e.toTagValue()).join(' ')}',
      );

      var score = 0;
      var allMatched = true;
      for (final token in tokens) {
        if (titleNorm.contains(token)) {
          score += titleNorm.startsWith(token) ? 10 : 6;
        } else if (altNorm.contains(token)) {
          score += 5;
        } else if (creatorsNorm.contains(token)) {
          score += 4;
        } else if (bodyNorm.contains(token)) {
          score += 2;
        } else {
          allMatched = false;
          break;
        }
      }

      if (allMatched) {
        scored.add((work: work, score: score));
      }
    }

    scored.sort((a, b) {
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      return b.work.updatedAt.compareTo(a.work.updatedAt);
    });

    return List.unmodifiable(scored.map((e) => e.work));
  }

  @override
  List<ChapterEntity> getChaptersForWork(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) {
    final normalizedLang = language?.trim().toLowerCase();
    final matches = _chapters.values
        .where((ch) {
          if (ch.workCoordinate != workCoordinate) return false;
          if (normalizedLang != null &&
              normalizedLang.isNotEmpty &&
              ch.language.toLowerCase() != normalizedLang) {
            return false;
          }
          return true;
        })
        .toList()
      ..sort((a, b) {
        final numCmp = a.chapterNumber.compareTo(b.chapterNumber);
        if (numCmp != 0) return numCmp;
        return a.publishedAt.compareTo(b.publishedAt);
      });

    return List.unmodifiable(matches);
  }

  @override
  List<ReviewEntity> getReviewsForWork(AddressableCoordinate workCoordinate) {
    final matches = _reviews.values
        .where((r) => r.workCoordinate == workCoordinate)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List.unmodifiable(matches);
  }

  @override
  ({double average, int count}) getWorkRatingSummary(
    AddressableCoordinate workCoordinate,
  ) {
    final reviews = getReviewsForWork(workCoordinate);
    if (reviews.isEmpty) return (average: 0.0, count: 0);

    // Garante no máximo 1 voto por autor mesmo se houver múltiplos d-tags.
    final latestByAuthor = <String, ReviewEntity>{};
    for (final review in reviews) {
      final prev = latestByAuthor[review.authorPubKey];
      if (prev == null || review.createdAt.isAfter(prev.createdAt)) {
        latestByAuthor[review.authorPubKey] = review;
      }
    }

    final total = latestByAuthor.values.fold<double>(
      0.0,
      (sum, r) => sum + r.normalizedScore10,
    );
    return (
      average: total / latestByAuthor.length,
      count: latestByAuthor.length,
    );
  }

  @override
  List<ChapterCommentEntity> getCommentsForAddress(
    AddressableCoordinate rootAddress,
  ) {
    final matches = _comments.values
        .where((c) => c.rootAddress == rootAddress)
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List.unmodifiable(matches);
  }

  @override
  List<ReadingListEntity> getReadingLists(String ownerPubKey) {
    final pk = ownerPubKey.toLowerCase();
    final matches = _readingLists.values
        .where((l) => l.ownerPubKey == pk)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List.unmodifiable(matches);
  }

  @override
  DateTime? getLastSeen(String cursorKey) => _lastSeenByCursor[cursorKey];

  @override
  void setLastSeen(String cursorKey, DateTime timestamp) {
    final utc = timestamp.toUtc();
    final prev = _lastSeenByCursor[cursorKey];
    if (prev == null || utc.isAfter(prev)) {
      _lastSeenByCursor[cursorKey] = utc;
    }
  }

  @override
  String exportSnapshotJson() {
    final payload = <String, dynamic>{
      'v': 1,
      'events': _eventsById.values.map((e) => e.toMap()).toList(growable: false),
      'cursors': _lastSeenByCursor.map(
        (k, v) => MapEntry(k, v.millisecondsSinceEpoch ~/ 1000),
      ),
    };
    return jsonEncode(payload);
  }

  @override
  int importSnapshotJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return 0;

    var imported = 0;
    final events = decoded['events'];
    if (events is List) {
      for (final item in events) {
        if (item is! Map<String, dynamic>) continue;
        final createdAtSec = item['created_at'];
        final rawTags = item['tags'];
        if (item['id'] is! String ||
            item['kind'] is! int ||
            item['pubkey'] is! String ||
            item['sig'] is! String ||
            createdAtSec is! int ||
            rawTags is! List) {
          continue;
        }

        final event = NostrEvent(
          id: item['id'] as String,
          kind: item['kind'] as int,
          pubkey: item['pubkey'] as String,
          content: item['content'] is String ? item['content'] as String : '',
          sig: item['sig'] as String,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            createdAtSec * 1000,
            isUtc: true,
          ),
          tags: rawTags
              .whereType<List>()
              .map((t) => t.map((e) => e.toString()).toList(growable: false))
              .toList(growable: false),
        );

        if (upsertEvent(event)) imported++;
      }
    }

    final cursors = decoded['cursors'];
    if (cursors is Map) {
      for (final entry in cursors.entries) {
        if (entry.key is String && entry.value is int) {
          setLastSeen(
            entry.key as String,
            DateTime.fromMillisecondsSinceEpoch(
              (entry.value as int) * 1000,
              isUtc: true,
            ),
          );
        }
      }
    }

    return imported;
  }

  @override
  int reindexCatalogEvents() {
    var count = 0;
    for (final event in _eventsById.values) {
      if (event.kind == NostrKinds.daoStreamWork ||
          event.kind == NostrKinds.daoStreamChapter) {
        _projectEvent(event);
        count++;
      }
    }
    return count;
  }

  @override
  Future<int> reindexCatalogEventsChunked({int chunkSize = 20}) async =>
      reindexCatalogEvents();

  @override
  void clear() {
    _eventsById.clear();
    _replaceableKeyToId.clear();
    _addressableKeyToId.clear();
    _deletedIdsByAuthor.clear();
    _deletedCoordTimestamp.clear();
    _profiles.clear();
    _relayLists.clear();
    _muteLists.clear();
    _works.clear();
    _chapters.clear();
    _reviews.clear();
    _readingLists.clear();
    _comments.clear();
    _lastSeenByCursor.clear();
  }

  String _normalizeSearchText(String input) {
    const replacements = <String, String>{
      'á': 'a',
      'à': 'a',
      'â': 'a',
      'ã': 'a',
      'ä': 'a',
      'é': 'e',
      'è': 'e',
      'ê': 'e',
      'ë': 'e',
      'í': 'i',
      'ì': 'i',
      'î': 'i',
      'ï': 'i',
      'ó': 'o',
      'ò': 'o',
      'ô': 'o',
      'õ': 'o',
      'ö': 'o',
      'ú': 'u',
      'ù': 'u',
      'û': 'u',
      'ü': 'u',
      'ç': 'c',
      'ñ': 'n',
    };
    final lower = input.trim().toLowerCase();
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      buffer.write(replacements[ch] ?? ch);
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ');
  }
}

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../core/crypto/catalog_envelope_crypto.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/observability/app_logger.dart';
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
import 'cache_persistence.dart';
import 'local_event_store.dart';

/// Adaptador nativo **SQLite3 + FTS5** implementando [IManagedLocalEventStore].
///
/// Projetado para grandes catálogos offline-first:
/// - Reconciliação síncrona completa **NIP-01** (regular, replaceable, addressable)
///   e **NIP-09** (deleções verificadas por autor, sem forjamento de terceiros);
/// - Índice **SQLite FTS5** (`unicode61 remove_diacritics 2`) com ranking BM25
///   ponderado (`título > alt_titles > criadores > sinopse/gêneros/tags`);
/// - Modo WAL (`PRAGMA journal_mode = WAL`) para escritas rápidas e seguras;
/// - Migração automática única de snapshots JSON legados (`daostream_events_v1.json`).
class SqliteFtsLocalEventStore implements IManagedLocalEventStore {
  final Database _db;
  final String? _dbFilePath;
  final ICachePersistence? _legacyJsonPersistence;
  final AppLogger? _logger;

  final ProfileMapper _profileMapper;
  final WorkMapper _workMapper;
  final ChapterMapper _chapterMapper;
  final ReviewMapper _reviewMapper;
  final ReadingListMapper _readingListMapper;
  final ChapterCommentMapper _commentMapper;
  final RelayListMapper _relayListMapper;
  final ModerationMapper _moderationMapper;

  bool _hydrated = false;
  bool _disposed = false;
  static const int _maxKnownIdsCache = 6000;
  final LinkedHashSet<String> _knownEventIds = LinkedHashSet<String>();

  SqliteFtsLocalEventStore._({
    required Database db,
    String? dbFilePath,
    ICachePersistence? legacyJsonPersistence,
    AppLogger? logger,
    ProfileMapper? profileMapper,
    WorkMapper? workMapper,
    ChapterMapper? chapterMapper,
    ReviewMapper? reviewMapper,
    ReadingListMapper? readingListMapper,
    ChapterCommentMapper? commentMapper,
    RelayListMapper? relayListMapper,
    ModerationMapper? moderationMapper,
  }) : _db = db,
       _dbFilePath = dbFilePath,
       _legacyJsonPersistence = legacyJsonPersistence,
       _logger = logger,
       _profileMapper = profileMapper ?? ProfileMapper(),
       _workMapper = workMapper ?? WorkMapper(),
       _chapterMapper = chapterMapper ?? ChapterMapper(),
       _reviewMapper = reviewMapper ?? ReviewMapper(),
       _readingListMapper = readingListMapper ?? ReadingListMapper(),
       _commentMapper = commentMapper ?? ChapterCommentMapper(),
       _relayListMapper = relayListMapper ?? RelayListMapper(),
       _moderationMapper = moderationMapper ?? ModerationMapper() {
    _initializeSchema();
  }

  /// Cria uma instância em memória (`:memory:`) — ideal para testes unitários.
  factory SqliteFtsLocalEventStore.inMemory({
    ICachePersistence? legacyJsonPersistence,
    AppLogger? logger,
    CatalogKeyRing? keyRing,
  }) {
    final db = sqlite3.openInMemory();
    return SqliteFtsLocalEventStore._(
      db: db,
      legacyJsonPersistence: legacyJsonPersistence,
      logger: logger,
      workMapper: WorkMapper(keyRing: keyRing),
      chapterMapper: ChapterMapper(keyRing: keyRing),
    );
  }

  /// Abre (ou cria) um banco SQLite persistente em [dbFilePath].
  factory SqliteFtsLocalEventStore.file(
    String dbFilePath, {
    ICachePersistence? legacyJsonPersistence,
    AppLogger? logger,
    CatalogKeyRing? keyRing,
  }) {
    final file = File(dbFilePath);
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    final db = sqlite3.open(dbFilePath);
    return SqliteFtsLocalEventStore._(
      db: db,
      dbFilePath: dbFilePath,
      legacyJsonPersistence: legacyJsonPersistence,
      logger: logger,
      workMapper: WorkMapper(keyRing: keyRing),
      chapterMapper: ChapterMapper(keyRing: keyRing),
    );
  }

  @override
  String get storageEngineLabel => 'SQLite FTS5';

  @override
  bool get isHydrated => _hydrated;

  void _initializeSchema() {
    if (_dbFilePath != null) {
      _db.execute('PRAGMA journal_mode = WAL;');
      _db.execute('PRAGMA synchronous = NORMAL;');
      _db.execute('PRAGMA temp_store = MEMORY;');
      _db.execute('PRAGMA cache_size = -8000;');
    }
    _db.execute('PRAGMA foreign_keys = ON;');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS events (
        id TEXT PRIMARY KEY NOT NULL,
        kind INTEGER NOT NULL,
        pubkey TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL,
        replaceable_key TEXT,
        coord_key TEXT,
        raw_json TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_events_kind_pubkey
        ON events(kind, pubkey);
      CREATE UNIQUE INDEX IF NOT EXISTS idx_events_replaceable
        ON events(replaceable_key) WHERE replaceable_key IS NOT NULL;
      CREATE UNIQUE INDEX IF NOT EXISTS idx_events_coord
        ON events(coord_key) WHERE coord_key IS NOT NULL;

      CREATE TABLE IF NOT EXISTS deleted_events (
        author_pubkey TEXT NOT NULL,
        target_event_id TEXT NOT NULL,
        PRIMARY KEY (author_pubkey, target_event_id)
      );

      CREATE TABLE IF NOT EXISTS deleted_coords (
        coord_key TEXT PRIMARY KEY NOT NULL,
        deleted_at_ms INTEGER NOT NULL
      );

      CREATE TABLE IF NOT EXISTS works_index (
        coord_key TEXT PRIMARY KEY NOT NULL,
        event_id TEXT NOT NULL,
        creator_pubkey TEXT NOT NULL,
        work_type TEXT NOT NULL,
        status TEXT NOT NULL,
        content_rating TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        genres_space TEXT NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_works_updated
        ON works_index(updated_at_ms DESC);
      CREATE INDEX IF NOT EXISTS idx_works_filters
        ON works_index(content_rating, work_type, status, updated_at_ms DESC);

      CREATE VIRTUAL TABLE IF NOT EXISTS works_fts USING fts5(
        coord_key UNINDEXED,
        title,
        alt_titles,
        creators,
        body,
        tokenize = 'unicode61 remove_diacritics 2'
      );

      CREATE TABLE IF NOT EXISTS chapters_index (
        coord_key TEXT PRIMARY KEY NOT NULL,
        event_id TEXT NOT NULL,
        work_coord TEXT NOT NULL,
        language TEXT NOT NULL,
        chapter_number REAL NOT NULL,
        published_at_ms INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_chapters_work
        ON chapters_index(work_coord, chapter_number ASC, published_at_ms ASC);

      CREATE TABLE IF NOT EXISTS reviews_index (
        coord_key TEXT PRIMARY KEY NOT NULL,
        event_id TEXT NOT NULL,
        work_coord TEXT NOT NULL,
        author_pubkey TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_reviews_work
        ON reviews_index(work_coord, created_at_ms DESC);

      CREATE TABLE IF NOT EXISTS comments_index (
        event_id TEXT PRIMARY KEY NOT NULL,
        root_address TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_comments_root
        ON comments_index(root_address, created_at_ms ASC);

      CREATE TABLE IF NOT EXISTS reading_lists_index (
        coord_key TEXT PRIMARY KEY NOT NULL,
        event_id TEXT NOT NULL,
        owner_pubkey TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_reading_lists_owner
        ON reading_lists_index(owner_pubkey, updated_at_ms DESC);

      CREATE TABLE IF NOT EXISTS cursors (
        cursor_key TEXT PRIMARY KEY NOT NULL,
        last_seen_ms INTEGER NOT NULL
      );
    ''');
  }

  /// No SQLite os dados já estão persistidos em disco desde o primeiro acesso.
  /// Se o banco estiver vazio e existir um snapshot JSON legado, migra automaticamente.
  @override
  Future<int> hydrate() async {
    if (_hydrated || _disposed) return 0;
    _hydrated = true;

    final existingRows = _db.select('SELECT COUNT(*) AS c FROM events');
    final existingCount = (existingRows.first['c'] as num?)?.toInt() ?? 0;
    if (existingCount > 0 || _legacyJsonPersistence == null) {
      return existingCount;
    }

    try {
      final raw = await _legacyJsonPersistence.readSnapshot();
      if (raw == null || raw.trim().isEmpty) return 0;
      final migrated = importSnapshotJson(raw);
      _logger?.info(
        'SqliteStore',
        'Migração automática JSON → SQLite FTS5 concluída ($migrated eventos).',
      );
      return migrated;
    } catch (error) {
      _logger?.warning(
        'SqliteStore',
        'Falha ao migrar snapshot JSON legado; seguindo com banco SQLite limpo.',
        error: error,
      );
      return 0;
    }
  }

  @override
  Future<void> flushNow() async {
    if (_disposed || _dbFilePath == null) return;
    try {
      _db.execute('PRAGMA wal_checkpoint(PASSIVE);');
    } catch (e) {
      _logger?.warning(
        'SqliteFtsStore',
        'WAL passive checkpoint failed (best-effort)',
        error: e,
      );
    }
  }

  @override
  Future<int> persistedSizeBytes() async {
    if (_dbFilePath == null) return 0;
    var total = 0;
    for (final suffix in const ['', '-wal', '-shm']) {
      final f = File('$_dbFilePath$suffix');
      if (await f.exists()) {
        total += await f.length();
      }
    }
    return total;
  }

  @override
  Future<void> clearAll() async {
    clear();
    if (!_disposed && _dbFilePath != null) {
      try {
        _db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
        _db.execute('VACUUM;');
      } catch (e) {
        _logger?.warning(
          'SqliteFtsStore',
          'SQLite WAL truncate / VACUUM failed during clearAll',
          error: e,
        );
      }
    }
    await _legacyJsonPersistence?.deleteSnapshot();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _db.dispose();
  }

  @override
  bool upsertEvent(NostrEvent event) {
    if (_disposed) return false;
    final id = event.id?.toLowerCase();
    final kind = event.kind;
    final createdAt = event.createdAt?.toUtc();
    final pubkey = event.pubkey.toLowerCase();

    if (id == null || kind == null || createdAt == null) return false;
    final createdAtMs = createdAt.millisecondsSinceEpoch;

    // 1. Reconciliação NIP-09 (`kind: 5` Event Deletion).
    if (kind == NostrKinds.eventDeletion) {
      final deletion = _moderationMapper.tryParseDeletion(event);
      if (deletion == null) return false;
      _db.execute('BEGIN IMMEDIATE');
      try {
        _applyDeletionInTx(deletion);
        _db.execute(
          '''
          INSERT OR REPLACE INTO events
            (id, kind, pubkey, created_at_ms, replaceable_key, coord_key, raw_json)
          VALUES (?, ?, ?, ?, NULL, NULL, ?)
          ''',
          [id, kind, pubkey, createdAtMs, jsonEncode(event.toMap())],
        );
        _db.execute('COMMIT');
        return true;
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    }

    // 2. Fast-path em memória: evita 2 queries SQLite em eventos duplicados já gravados.
    if (_knownEventIds.contains(id)) return false;

    // 3. Rejeitar evento já deletado pelo próprio autor (NIP-09).
    final deletedCheck = _db.select(
      'SELECT 1 FROM deleted_events WHERE author_pubkey = ? AND target_event_id = ? LIMIT 1',
      [pubkey, id],
    );
    if (deletedCheck.isNotEmpty) return false;

    // 4. Deduplicação por `id` no disco.
    final existingSameId = _db.select(
      'SELECT 1 FROM events WHERE id = ? LIMIT 1',
      [id],
    );
    if (existingSameId.isNotEmpty) {
      _rememberKnownId(id);
      return false;
    }

    String? replaceableKey;
    String? coordKey;
    String? idToEvict;

    // 4. Resolução NIP-01 Replaceable (0, 3, 10000..19999).
    if (_isReplaceable(kind)) {
      replaceableKey = '$kind:$pubkey';
      final rows = _db.select(
        'SELECT id, created_at_ms FROM events WHERE replaceable_key = ? LIMIT 1',
        [replaceableKey],
      );
      if (rows.isNotEmpty) {
        final existingId = rows.first['id'] as String;
        final existingMs = (rows.first['created_at_ms'] as num).toInt();
        if (!_shouldReplaceMeta(existingMs, existingId, createdAtMs, id)) {
          return false;
        }
        idToEvict = existingId;
      }
    }

    // 5. Resolução NIP-01 Addressable (30000..39999).
    if (_isAddressable(kind)) {
      final dTag = _extractDTag(event);
      if (dTag == null) return false;
      coordKey = '$kind:$pubkey:$dTag';

      final delCoord = _db.select(
        'SELECT deleted_at_ms FROM deleted_coords WHERE coord_key = ? LIMIT 1',
        [coordKey],
      );
      if (delCoord.isNotEmpty) {
        final deletedAtMs = (delCoord.first['deleted_at_ms'] as num).toInt();
        if (createdAtMs <= deletedAtMs) return false;
      }

      final rows = _db.select(
        'SELECT id, created_at_ms FROM events WHERE coord_key = ? LIMIT 1',
        [coordKey],
      );
      if (rows.isNotEmpty) {
        final existingId = rows.first['id'] as String;
        final existingMs = (rows.first['created_at_ms'] as num).toInt();
        if (!_shouldReplaceMeta(existingMs, existingId, createdAtMs, id)) {
          return false;
        }
        idToEvict = existingId;
      }
    }

    _db.execute('BEGIN IMMEDIATE');
    try {
      if (idToEvict != null) {
        _removeEventByIdInTx(idToEvict);
      }

      _db.execute(
        '''
        INSERT INTO events
          (id, kind, pubkey, created_at_ms, replaceable_key, coord_key, raw_json)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          id,
          kind,
          pubkey,
          createdAtMs,
          replaceableKey,
          coordKey,
          jsonEncode(event.toMap()),
        ],
      );

      _projectEventInTx(event, id);
      _db.execute('COMMIT');
      _rememberKnownId(id);
      return true;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _applyDeletionInTx(DeletionRequestEntity deletion) {
    final author = deletion.authorPubKey.toLowerCase();
    final deletionMs = deletion.createdAt.toUtc().millisecondsSinceEpoch;

    for (final targetId in deletion.targetEventIds) {
      final normId = targetId.toLowerCase();
      _db.execute(
        'INSERT OR IGNORE INTO deleted_events (author_pubkey, target_event_id) VALUES (?, ?)',
        [author, normId],
      );
      final rows = _db.select(
        'SELECT pubkey FROM events WHERE id = ? LIMIT 1',
        [normId],
      );
      // Regra crítica NIP-09: somente o autor original pode deletar seu evento.
      if (rows.isNotEmpty && (rows.first['pubkey'] as String) == author) {
        _removeEventByIdInTx(normId);
      }
    }

    for (final coord in deletion.targetCoordinates) {
      if (coord.pubkey.toLowerCase() != author) continue;
      final coordKey = coord.toTagValue();

      final prev = _db.select(
        'SELECT deleted_at_ms FROM deleted_coords WHERE coord_key = ? LIMIT 1',
        [coordKey],
      );
      if (prev.isEmpty || deletionMs > (prev.first['deleted_at_ms'] as num).toInt()) {
        _db.execute(
          'INSERT OR REPLACE INTO deleted_coords (coord_key, deleted_at_ms) VALUES (?, ?)',
          [coordKey, deletionMs],
        );
      }

      final rows = _db.select(
        'SELECT id, pubkey, created_at_ms FROM events WHERE coord_key = ? LIMIT 1',
        [coordKey],
      );
      if (rows.isNotEmpty) {
        final existingId = rows.first['id'] as String;
        final existingPubKey = rows.first['pubkey'] as String;
        final existingMs = (rows.first['created_at_ms'] as num).toInt();
        if (existingPubKey == author && existingMs <= deletionMs) {
          _removeEventByIdInTx(existingId);
        }
      }
    }
  }

  void _removeEventByIdInTx(String id) {
    final rows = _db.select(
      'SELECT kind, coord_key FROM events WHERE id = ? LIMIT 1',
      [id],
    );
    if (rows.isEmpty) return;

    final kind = (rows.first['kind'] as num).toInt();
    final coordKey = rows.first['coord_key'] as String?;

    _db.execute('DELETE FROM events WHERE id = ?', [id]);

    if (coordKey != null) {
      switch (kind) {
        case NostrKinds.daoStreamWork:
          _db.execute('DELETE FROM works_index WHERE coord_key = ?', [coordKey]);
          _db.execute('DELETE FROM works_fts WHERE coord_key = ?', [coordKey]);
          break;
        case NostrKinds.daoStreamChapter:
          _db.execute('DELETE FROM chapters_index WHERE coord_key = ?', [coordKey]);
          break;
        case NostrKinds.daoStreamReview:
          _db.execute('DELETE FROM reviews_index WHERE coord_key = ?', [coordKey]);
          break;
        case NostrKinds.bookmarkSet:
          _db.execute('DELETE FROM reading_lists_index WHERE coord_key = ?', [coordKey]);
          break;
      }
    }

    if (kind == NostrKinds.comment) {
      _db.execute('DELETE FROM comments_index WHERE event_id = ?', [id]);
    }
  }

  void _projectEventInTx(NostrEvent event, String eventId) {
    switch (event.kind) {
      case NostrKinds.daoStreamWork:
        final work = _workMapper.tryFromNostrEvent(event);
        if (work == null) return;
        final coordKey = work.canonicalKey;
        final genresSpace = work.genres.isEmpty
            ? ''
            : ' ${work.genres.map((g) => g.id.toLowerCase()).join(' ')} ';

        _db.execute(
          '''
          INSERT OR REPLACE INTO works_index
            (coord_key, event_id, creator_pubkey, work_type, status, content_rating, updated_at_ms, genres_space)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          ''',
          [
            coordKey,
            eventId,
            work.creatorPubKey.toLowerCase(),
            work.workType.name,
            work.status.name,
            work.contentRating.name,
            work.updatedAt.toUtc().millisecondsSinceEpoch,
            genresSpace,
          ],
        );

        _db.execute('DELETE FROM works_fts WHERE coord_key = ?', [coordKey]);
        final altTitlesText = work.altTitles.map((a) => a.title).join(' ');
        final creatorsText = [
          ...work.authors.map((a) => a.name),
          ...work.artists.map((a) => a.name),
        ].join(' ');
        final bodyText = [
          work.summary,
          work.extendedSynopsis,
          ...work.genres.map((g) => '${g.id} ${g.name}'),
          ...work.freeTags,
          ...work.externalIds.map((e) => e.toTagValue().replaceAll(':', ' ')),
        ].join(' ');

        _db.execute(
          '''
          INSERT INTO works_fts (coord_key, title, alt_titles, creators, body)
          VALUES (?, ?, ?, ?, ?)
          ''',
          [coordKey, work.title, altTitlesText, creatorsText, bodyText],
        );
        break;

      case NostrKinds.daoStreamChapter:
        final chapter = _chapterMapper.tryFromNostrEvent(event);
        if (chapter == null) return;
        _db.execute(
          '''
          INSERT OR REPLACE INTO chapters_index
            (coord_key, event_id, work_coord, language, chapter_number, published_at_ms)
          VALUES (?, ?, ?, ?, ?, ?)
          ''',
          [
            chapter.coordinate.toTagValue(),
            eventId,
            chapter.workCoordinate.toTagValue(),
            chapter.language.toLowerCase(),
            chapter.chapterNumber,
            chapter.publishedAt.toUtc().millisecondsSinceEpoch,
          ],
        );
        break;

      case NostrKinds.daoStreamReview:
        final review = _reviewMapper.tryFromNostrEvent(event);
        if (review == null || review.workCoordinate == null) return;
        _db.execute(
          '''
          INSERT OR REPLACE INTO reviews_index
            (coord_key, event_id, work_coord, author_pubkey, created_at_ms)
          VALUES (?, ?, ?, ?, ?)
          ''',
          [
            review.coordinate.toTagValue(),
            eventId,
            review.workCoordinate!.toTagValue(),
            review.authorPubKey.toLowerCase(),
            review.createdAt.toUtc().millisecondsSinceEpoch,
          ],
        );
        break;

      case NostrKinds.bookmarkSet:
        final list = _readingListMapper.tryFromNostrEvent(event);
        if (list == null) return;
        _db.execute(
          '''
          INSERT OR REPLACE INTO reading_lists_index
            (coord_key, event_id, owner_pubkey, updated_at_ms)
          VALUES (?, ?, ?, ?)
          ''',
          [
            list.coordinate.toTagValue(),
            eventId,
            list.ownerPubKey.toLowerCase(),
            list.updatedAt.toUtc().millisecondsSinceEpoch,
          ],
        );
        break;

      case NostrKinds.comment:
        final comment = _commentMapper.tryFromNostrEvent(event);
        if (comment == null) return;
        _db.execute(
          '''
          INSERT OR REPLACE INTO comments_index
            (event_id, root_address, created_at_ms)
          VALUES (?, ?, ?)
          ''',
          [
            comment.id,
            comment.rootAddress.toTagValue(),
            comment.createdAt.toUtc().millisecondsSinceEpoch,
          ],
        );
        break;
    }
  }

  @override
  UserProfileEntity? getProfile(String pubkey) {
    if (_disposed) return null;
    final event = _loadReplaceableEvent(NostrKinds.metadata, pubkey);
    return event != null ? _profileMapper.tryFromNostrEvent(event) : null;
  }

  @override
  List<UserProfileEntity> searchProfiles(String query, {int limit = 25}) {
    if (_disposed) return const <UserProfileEntity>[];
    final q = query.trim().toLowerCase();
    final rows = _db.select(
      'SELECT raw_json FROM events WHERE kind = ? ORDER BY created_at_ms DESC LIMIT 400',
      [NostrKinds.metadata],
    );
    final seenPubKeys = <String>{};
    final results = <UserProfileEntity>[];
    for (final row in rows) {
      final event = _decodeEventJson(row['raw_json'] as String);
      if (event == null) continue;
      final profile = _profileMapper.tryFromNostrEvent(event);
      if (profile == null) continue;
      if (!seenPubKeys.add(profile.pubKey)) continue;
      final matches =
          q.isEmpty ||
          profile.pubKey.toLowerCase().contains(q) ||
          (profile.displayName ?? '').toLowerCase().contains(q) ||
          profile.name.toLowerCase().contains(q) ||
          (profile.nip05 ?? '').toLowerCase().contains(q) ||
          (profile.about ?? '').toLowerCase().contains(q);
      if (matches) {
        results.add(profile);
        if (results.length >= limit) break;
      }
    }
    return results;
  }

  @override
  RelayListEntity? getRelayList(String pubkey) {
    if (_disposed) return null;
    final event = _loadReplaceableEvent(NostrKinds.relayList, pubkey);
    return event != null ? _relayListMapper.tryFromNostrEvent(event) : null;
  }

  @override
  MuteListEntity? getMuteList(String pubkey) {
    if (_disposed) return null;
    final event = _loadReplaceableEvent(NostrKinds.muteList, pubkey);
    return event != null ? _moderationMapper.tryParseMuteList(event) : null;
  }

  @override
  WorkEntity? getWork(AddressableCoordinate coordinate) {
    if (_disposed) return null;
    final rows = _db.select(
      'SELECT raw_json FROM events WHERE coord_key = ? LIMIT 1',
      [coordinate.toTagValue()],
    );
    if (rows.isEmpty) return null;
    final event = _decodeEventJson(rows.first['raw_json'] as String);
    return event != null ? _workMapper.tryFromNostrEvent(event) : null;
  }

  @override
  List<WorkEntity> searchWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) {
    if (_disposed) return const [];

    final ftsQuery = _buildSafeFtsQuery(query ?? '');
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (!includeNsfw) {
      whereClauses.add('w.content_rating != ?');
      args.add(ContentRating.nsfw.name);
    }
    if (workType != null) {
      whereClauses.add('w.work_type = ?');
      args.add(workType.name);
    }
    if (status != null) {
      whereClauses.add('w.status = ?');
      args.add(status.name);
    }
    final normGenre = genreSlug?.trim().toLowerCase();
    if (normGenre != null && normGenre.isNotEmpty) {
      whereClauses.add('w.genres_space LIKE ?');
      args.add('% $normGenre %');
    }

    ResultSet rows;
    if (ftsQuery != null) {
      final filterSql = whereClauses.isEmpty
          ? ''
          : 'AND ${whereClauses.join(' AND ')}';
      rows = _db.select(
        '''
        SELECT e.raw_json
        FROM works_fts
        INNER JOIN works_index w ON w.coord_key = works_fts.coord_key
        INNER JOIN events e ON e.id = w.event_id
        WHERE works_fts MATCH ? $filterSql
        ORDER BY bm25(works_fts, 0.0, 10.0, 5.0, 4.0, 2.0) ASC,
                 w.updated_at_ms DESC
        ''',
        [ftsQuery, ...args],
      );
    } else {
      final filterSql = whereClauses.isEmpty
          ? ''
          : 'WHERE ${whereClauses.join(' AND ')}';
      rows = _db.select(
        '''
        SELECT e.raw_json
        FROM works_index w
        INNER JOIN events e ON e.id = w.event_id
        $filterSql
        ORDER BY w.updated_at_ms DESC
        ''',
        args,
      );
    }

    final results = <WorkEntity>[];
    for (final row in rows) {
      final event = _decodeEventJson(row['raw_json'] as String);
      if (event == null) continue;
      final work = _workMapper.tryFromNostrEvent(event);
      if (work != null) results.add(work);
    }
    return List<WorkEntity>.unmodifiable(results);
  }

  @override
  List<ChapterEntity> getChaptersForWork(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) {
    if (_disposed) return const [];
    final normLang = language?.trim().toLowerCase();
    final hasLang = normLang != null && normLang.isNotEmpty;

    final rows = _db.select(
      hasLang
          ? '''
            SELECT e.raw_json
            FROM chapters_index c
            INNER JOIN events e ON e.id = c.event_id
            WHERE c.work_coord = ? AND c.language = ?
            ORDER BY c.chapter_number ASC, c.published_at_ms ASC
            '''
          : '''
            SELECT e.raw_json
            FROM chapters_index c
            INNER JOIN events e ON e.id = c.event_id
            WHERE c.work_coord = ?
            ORDER BY c.chapter_number ASC, c.published_at_ms ASC
            ''',
      hasLang ? [workCoordinate.toTagValue(), normLang] : [workCoordinate.toTagValue()],
    );

    final chapters = <ChapterEntity>[];
    for (final row in rows) {
      final event = _decodeEventJson(row['raw_json'] as String);
      if (event == null) continue;
      final ch = _chapterMapper.tryFromNostrEvent(event);
      if (ch != null) chapters.add(ch);
    }
    return List<ChapterEntity>.unmodifiable(chapters);
  }

  @override
  List<ReviewEntity> getReviewsForWork(AddressableCoordinate workCoordinate) {
    if (_disposed) return const [];
    final rows = _db.select(
      '''
      SELECT e.raw_json
      FROM reviews_index r
      INNER JOIN events e ON e.id = r.event_id
      WHERE r.work_coord = ?
      ORDER BY r.created_at_ms DESC
      ''',
      [workCoordinate.toTagValue()],
    );

    final reviews = <ReviewEntity>[];
    for (final row in rows) {
      final event = _decodeEventJson(row['raw_json'] as String);
      if (event == null) continue;
      final rev = _reviewMapper.tryFromNostrEvent(event);
      if (rev != null) reviews.add(rev);
    }
    return List<ReviewEntity>.unmodifiable(reviews);
  }

  @override
  ({double average, int count}) getWorkRatingSummary(
    AddressableCoordinate workCoordinate,
  ) {
    final reviews = getReviewsForWork(workCoordinate);
    if (reviews.isEmpty) return (average: 0.0, count: 0);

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
    if (_disposed) return const [];
    final rows = _db.select(
      '''
      SELECT e.raw_json
      FROM comments_index c
      INNER JOIN events e ON e.id = c.event_id
      WHERE c.root_address = ?
      ORDER BY c.created_at_ms ASC
      ''',
      [rootAddress.toTagValue()],
    );

    final comments = <ChapterCommentEntity>[];
    for (final row in rows) {
      final event = _decodeEventJson(row['raw_json'] as String);
      if (event == null) continue;
      final cm = _commentMapper.tryFromNostrEvent(event);
      if (cm != null) comments.add(cm);
    }
    return List<ChapterCommentEntity>.unmodifiable(comments);
  }

  @override
  List<ReadingListEntity> getReadingLists(String ownerPubKey) {
    if (_disposed) return const [];
    final rows = _db.select(
      '''
      SELECT e.raw_json
      FROM reading_lists_index l
      INNER JOIN events e ON e.id = l.event_id
      WHERE l.owner_pubkey = ?
      ORDER BY l.updated_at_ms DESC
      ''',
      [ownerPubKey.toLowerCase()],
    );

    final lists = <ReadingListEntity>[];
    for (final row in rows) {
      final event = _decodeEventJson(row['raw_json'] as String);
      if (event == null) continue;
      final parsed = _readingListMapper.tryFromNostrEvent(event);
      if (parsed != null) lists.add(parsed);
    }
    return List<ReadingListEntity>.unmodifiable(lists);
  }

  @override
  DateTime? getLastSeen(String cursorKey) {
    if (_disposed) return null;
    final rows = _db.select(
      'SELECT last_seen_ms FROM cursors WHERE cursor_key = ? LIMIT 1',
      [cursorKey],
    );
    if (rows.isEmpty) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      (rows.first['last_seen_ms'] as num).toInt(),
      isUtc: true,
    );
  }

  @override
  void setLastSeen(String cursorKey, DateTime timestamp) {
    if (_disposed) return;
    final ms = timestamp.toUtc().millisecondsSinceEpoch;
    final existing = _db.select(
      'SELECT last_seen_ms FROM cursors WHERE cursor_key = ? LIMIT 1',
      [cursorKey],
    );
    if (existing.isEmpty || ms > (existing.first['last_seen_ms'] as num).toInt()) {
      _db.execute(
        'INSERT OR REPLACE INTO cursors (cursor_key, last_seen_ms) VALUES (?, ?)',
        [cursorKey, ms],
      );
    }
  }

  @override
  String exportSnapshotJson() {
    if (_disposed) return '{"v":1,"events":[],"cursors":{}}';
    final eventRows = _db.select('SELECT raw_json FROM events');
    final events = <Map<String, dynamic>>[];
    for (final row in eventRows) {
      try {
        final decoded = jsonDecode(row['raw_json'] as String);
        if (decoded is Map<String, dynamic>) events.add(decoded);
      } catch (e) {
        _logger?.warning(
          'SqliteFtsStore',
          'Skipping malformed event JSON during snapshot export',
          error: e,
        );
      }
    }

    final cursorRows = _db.select('SELECT cursor_key, last_seen_ms FROM cursors');
    final cursors = <String, int>{
      for (final row in cursorRows)
        row['cursor_key'] as String:
            (row['last_seen_ms'] as num).toInt() ~/ 1000,
    };

    return jsonEncode(<String, dynamic>{
      'v': 1,
      'events': events,
      'cursors': cursors,
    });
  }

  @override
  int importSnapshotJson(String rawJson) {
    if (_disposed) return 0;
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) return 0;

    var imported = 0;
    final events = decoded['events'];
    if (events is List) {
      for (final item in events) {
        if (item is! Map<String, dynamic>) continue;
        final event = _mapToNostrEvent(item);
        if (event != null && upsertEvent(event)) {
          imported++;
        }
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
    if (_disposed) return 0;
    // Só reindexa eventos de catálogo que ainda não estão em works_index/chapters_index
    // (ex.: eventos cifrados recebidos antes das chaves AES-256 chegarem do Gateway).
    final rows = _db.select(
      '''
      SELECT e.id, e.raw_json FROM events e
      WHERE (e.kind = ? AND NOT EXISTS (SELECT 1 FROM works_index w WHERE w.event_id = e.id))
         OR (e.kind = ? AND NOT EXISTS (SELECT 1 FROM chapters_index c WHERE c.event_id = e.id))
      ''',
      [NostrKinds.daoStreamWork, NostrKinds.daoStreamChapter],
    );
    if (rows.isEmpty) return 0;
    var reindexed = 0;
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final row in rows) {
        final id = row['id'] as String;
        final event = _decodeEventJson(row['raw_json'] as String);
        if (event == null) continue;
        _projectEventInTx(event, id);
        reindexed++;
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    return reindexed;
  }

  /// Versão assíncrona em lotes (mantém 60 FPS na UI thread ao destravar catálogos cifrados grandes).
  @override
  Future<int> reindexCatalogEventsChunked({int chunkSize = 20}) async {
    if (_disposed) return 0;
    final rows = _db.select(
      '''
      SELECT e.id, e.raw_json FROM events e
      WHERE (e.kind = ? AND NOT EXISTS (SELECT 1 FROM works_index w WHERE w.event_id = e.id))
         OR (e.kind = ? AND NOT EXISTS (SELECT 1 FROM chapters_index c WHERE c.event_id = e.id))
      ''',
      [NostrKinds.daoStreamWork, NostrKinds.daoStreamChapter],
    );
    if (rows.isEmpty) return 0;
    var reindexed = 0;
    for (var start = 0; start < rows.length; start += chunkSize) {
      if (_disposed) break;
      final end = (start + chunkSize).clamp(0, rows.length);
      _db.execute('BEGIN IMMEDIATE');
      try {
        for (var i = start; i < end; i++) {
          final row = rows[i];
          final id = row['id'] as String;
          final event = _decodeEventJson(row['raw_json'] as String);
          if (event == null) continue;
          _projectEventInTx(event, id);
          reindexed++;
        }
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
      if (end < rows.length) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return reindexed;
  }

  void _rememberKnownId(String id) {
    _knownEventIds.remove(id);
    _knownEventIds.add(id);
    if (_knownEventIds.length > _maxKnownIdsCache) {
      _knownEventIds.remove(_knownEventIds.first);
    }
  }

  @override
  void clear() {
    if (_disposed) return;
    _knownEventIds.clear();
    _db.execute('BEGIN IMMEDIATE');
    try {
      _db.execute('DELETE FROM events');
      _db.execute('DELETE FROM deleted_events');
      _db.execute('DELETE FROM deleted_coords');
      _db.execute('DELETE FROM works_index');
      _db.execute('DELETE FROM works_fts');
      _db.execute('DELETE FROM chapters_index');
      _db.execute('DELETE FROM reviews_index');
      _db.execute('DELETE FROM comments_index');
      _db.execute('DELETE FROM reading_lists_index');
      _db.execute('DELETE FROM cursors');
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  NostrEvent? _loadReplaceableEvent(int kind, String pubkey) {
    final key = '$kind:${pubkey.toLowerCase()}';
    final rows = _db.select(
      'SELECT raw_json FROM events WHERE replaceable_key = ? LIMIT 1',
      [key],
    );
    if (rows.isEmpty) return null;
    return _decodeEventJson(rows.first['raw_json'] as String);
  }

  static NostrEvent? _decodeEventJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      return _mapToNostrEvent(decoded);
    } catch (_) {
      return null;
    }
  }

  static NostrEvent? _mapToNostrEvent(Map<String, dynamic> item) {
    final createdAtSec = item['created_at'];
    final rawTags = item['tags'];
    if (item['id'] is! String ||
        item['kind'] is! int ||
        item['pubkey'] is! String ||
        item['sig'] is! String ||
        createdAtSec is! int ||
        rawTags is! List) {
      return null;
    }

    return NostrEvent(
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
  }

  /// Converte entrada livre do usuário em consulta FTS5 segura por prefixo
  /// (bloqueando erros de sintaxe por aspas, operadores booleanos ou símbolos).
  static String? _buildSafeFtsQuery(String input) {
    final matches = RegExp(
      r'[\p{L}\p{N}_]+',
      unicode: true,
    ).allMatches(input.trim());
    final tokens = matches
        .map((m) => m.group(0)!)
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return null;
    return tokens.map((t) => '"$t"*').join(' ');
  }

  static bool _isReplaceable(int kind) =>
      kind == NostrKinds.metadata ||
      kind == NostrKinds.followList ||
      (kind >= 10000 && kind < 20000);

  static bool _isAddressable(int kind) => kind >= 30000 && kind < 40000;

  static bool _shouldReplaceMeta(
    int existingMs,
    String existingId,
    int incomingMs,
    String incomingId,
  ) {
    if (incomingMs != existingMs) return incomingMs > existingMs;
    return incomingId.compareTo(existingId) < 0;
  }

  static String? _extractDTag(NostrEvent event) {
    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.length >= 2 && tag[0] == 'd' && tag[1].trim().isNotEmpty) {
        return tag[1].trim();
      }
    }
    return null;
  }
}

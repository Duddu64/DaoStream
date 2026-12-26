import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';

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
import 'cache_persistence.dart';
import 'local_event_store.dart';

/// Decorator de [ILocalEventStore] que adiciona hidratação offline-first no boot
/// e flush automático com debounce para [ICachePersistence].
class PersistentLocalEventStore implements IManagedLocalEventStore {
  final ILocalEventStore _delegate;
  final ICachePersistence _persistence;
  final Duration _flushDebounce;
  final AppLogger? _logger;

  Timer? _flushTimer;
  bool _dirty = false;
  bool _hydrated = false;

  PersistentLocalEventStore({
    ILocalEventStore? delegate,
    required ICachePersistence persistence,
    Duration flushDebounce = const Duration(seconds: 2),
    AppLogger? logger,
  }) : _delegate = delegate ?? IndexedLocalEventStore(),
       _persistence = persistence,
       _flushDebounce = flushDebounce,
       _logger = logger;

  @override
  String get storageEngineLabel => 'JSON Cache';

  @override
  bool get isHydrated => _hydrated;
  bool get hasPendingFlush => _dirty;

  /// Carrega snapshot salvo em disco para o índice local.
  @override
  Future<int> hydrate() async {
    if (_hydrated) return 0;
    _hydrated = true;
    try {
      final raw = await _persistence.readSnapshot();
      if (raw == null) return 0;
      final count = _delegate.importSnapshotJson(raw);
      _logger?.info('CacheStore', 'Cache local hidratado com $count eventos.');
      return count;
    } catch (error, stackTrace) {
      _logger?.warning(
        'CacheStore',
        'Falha ao hidratar snapshot local; seguindo com cache vazio.',
        error: error,
      );
      _logger?.debug('CacheStore', '$stackTrace');
      return 0;
    }
  }

  /// Força gravação imediata do snapshot atual no armazenamento persistente.
  @override
  Future<void> flushNow() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    try {
      final snapshot = _delegate.exportSnapshotJson();
      await _persistence.writeSnapshot(snapshot);
      _dirty = false;
    } catch (error) {
      _logger?.error('CacheStore', 'Falha ao gravar snapshot local.', error: error);
    }
  }

  @override
  Future<int> persistedSizeBytes() => _persistence.snapshotSizeBytes();

  @override
  Future<void> clearAll() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _dirty = false;
    _delegate.clear();
    await _persistence.deleteSnapshot();
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _flushTimer = null;
  }

  void _scheduleFlush() {
    _dirty = true;
    _flushTimer?.cancel();
    _flushTimer = Timer(_flushDebounce, () {
      unawaited(flushNow());
    });
  }

  @override
  bool upsertEvent(NostrEvent event) {
    final changed = _delegate.upsertEvent(event);
    if (changed) _scheduleFlush();
    return changed;
  }

  @override
  void setLastSeen(String cursorKey, DateTime timestamp) {
    _delegate.setLastSeen(cursorKey, timestamp);
    _scheduleFlush();
  }

  @override
  void clear() {
    _delegate.clear();
    _scheduleFlush();
  }

  @override
  String exportSnapshotJson() => _delegate.exportSnapshotJson();

  @override
  int importSnapshotJson(String rawJson) => _delegate.importSnapshotJson(rawJson);

  @override
  int reindexCatalogEvents() => _delegate.reindexCatalogEvents();

  @override
  Future<int> reindexCatalogEventsChunked({int chunkSize = 20}) =>
      _delegate.reindexCatalogEventsChunked(chunkSize: chunkSize);

  @override
  List<ChapterEntity> getChaptersForWork(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => _delegate.getChaptersForWork(workCoordinate, language: language);

  @override
  List<ChapterCommentEntity> getCommentsForAddress(
    AddressableCoordinate rootAddress,
  ) => _delegate.getCommentsForAddress(rootAddress);

  @override
  DateTime? getLastSeen(String cursorKey) => _delegate.getLastSeen(cursorKey);

  @override
  MuteListEntity? getMuteList(String pubkey) => _delegate.getMuteList(pubkey);

  @override
  UserProfileEntity? getProfile(String pubkey) => _delegate.getProfile(pubkey);

  @override
  List<UserProfileEntity> searchProfiles(String query, {int limit = 25}) =>
      _delegate.searchProfiles(query, limit: limit);

  @override
  List<ReadingListEntity> getReadingLists(String ownerPubKey) =>
      _delegate.getReadingLists(ownerPubKey);

  @override
  RelayListEntity? getRelayList(String pubkey) =>
      _delegate.getRelayList(pubkey);

  @override
  List<ReviewEntity> getReviewsForWork(AddressableCoordinate workCoordinate) =>
      _delegate.getReviewsForWork(workCoordinate);

  @override
  WorkEntity? getWork(AddressableCoordinate coordinate) =>
      _delegate.getWork(coordinate);

  @override
  ({double average, int count}) getWorkRatingSummary(
    AddressableCoordinate workCoordinate,
  ) => _delegate.getWorkRatingSummary(workCoordinate);

  @override
  List<WorkEntity> searchWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) => _delegate.searchWorks(
    query: query,
    workType: workType,
    genreSlug: genreSlug,
    status: status,
    includeNsfw: includeNsfw,
  );
}

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/chapter_comment.dart';
import '../../domain/entities/review.dart';
import '../../domain/entities/work.dart';
import '../../domain/repositories/work_repository.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/local_event_store.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/chapter_comment_mapper.dart';
import '../mappers/chapter_mapper.dart';
import '../mappers/review_mapper.dart';
import '../mappers/work_mapper.dart';

class WorkRepository implements IWorkRepository {
  final INostrDataSource _nostrDataSource;
  final ILocalEventStore _localStore;
  final WorkMapper _workMapper;
  final ChapterMapper _chapterMapper;
  final ReviewMapper _reviewMapper;
  final ChapterCommentMapper _commentMapper;

  WorkRepository({
    required INostrDataSource nostrDataSource,
    required ILocalEventStore localStore,
    WorkMapper? workMapper,
    ChapterMapper? chapterMapper,
    ReviewMapper? reviewMapper,
    ChapterCommentMapper? commentMapper,
  }) : _nostrDataSource = nostrDataSource,
       _localStore = localStore,
       _workMapper = workMapper ?? WorkMapper(),
       _chapterMapper = chapterMapper ?? ChapterMapper(),
       _reviewMapper = reviewMapper ?? ReviewMapper(),
       _commentMapper = commentMapper ?? ChapterCommentMapper();

  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) async* {
    final trimmedSearch = search?.trim();
    final isRemotePageOrSearch =
        until != null || (trimmedSearch != null && trimmedSearch.isNotEmpty);

    // 1. Offline-first: entrega catálogo local antes da rede (exceto paginação remota).
    if (!isRemotePageOrSearch) {
      for (final cached in _localStore.searchWorks(
        genreSlug: genreSlugs != null && genreSlugs.length == 1
            ? genreSlugs.first
            : null,
      )) {
        yield cached;
      }
    }

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.daoStreamWork],
        t: genreSlugs,
        limit: limit,
        since: since,
        until: until,
        additionalFilters: trimmedSearch != null && trimmedSearch.isNotEmpty
            ? <String, dynamic>{'search': trimmedSearch}
            : null,
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final work = _workMapper.tryFromNostrEvent(event);
      if (work != null) yield work;
    }
  }

  @override
  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) {
    return _localStore.searchWorks(
      query: query,
      workType: workType,
      genreSlug: genreSlug,
      status: status,
      includeNsfw: includeNsfw,
    );
  }

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) async* {
    for (final cached in _localStore.getChaptersForWork(
      workCoordinate,
      language: language,
    )) {
      yield cached;
    }

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.daoStreamChapter],
        a: [workCoordinate.toTagValue()],
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final chapter = _chapterMapper.tryFromNostrEvent(event);
      if (chapter == null) continue;
      if (language != null &&
          language.isNotEmpty &&
          chapter.language.toLowerCase() != language.toLowerCase()) {
        continue;
      }
      yield chapter;
    }
  }

  @override
  Stream<ReviewEntity> listenToReviews(
    AddressableCoordinate workCoordinate,
  ) async* {
    for (final cached in _localStore.getReviewsForWork(workCoordinate)) {
      yield cached;
    }

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.daoStreamReview],
        a: [workCoordinate.toTagValue()],
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final review = _reviewMapper.tryFromNostrEvent(event);
      if (review != null) yield review;
    }
  }

  @override
  ({double average, int count}) getRatingSummary(
    AddressableCoordinate workCoordinate,
  ) => _localStore.getWorkRatingSummary(workCoordinate);

  @override
  Stream<ChapterCommentEntity> listenToComments(
    AddressableCoordinate rootAddress,
  ) async* {
    for (final cached in _localStore.getCommentsForAddress(rootAddress)) {
      yield cached;
    }

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.comment],
        additionalFilters: <String, dynamic>{
          '#A': [rootAddress.toTagValue()],
        },
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final comment = _commentMapper.tryFromNostrEvent(event);
      if (comment != null) yield comment;
    }
  }

  @override
  Future<WorkEntity> publishWork({
    required WorkEntity work,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.daoStreamWork,
      content: work.extendedSynopsis.isNotEmpty
          ? work.extendedSynopsis
          : work.summary,
      tags: _workMapper.toTags(work),
      signer: signer,
    );
    _localStore.upsertEvent(event);
    return _workMapper.tryFromNostrEvent(event) ?? work;
  }

  @override
  Future<ChapterEntity> publishChapter({
    required ChapterEntity chapter,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.daoStreamChapter,
      content: chapter.releaseNotes ?? '',
      tags: _chapterMapper.toTags(chapter),
      signer: signer,
    );
    _localStore.upsertEvent(event);
    return _chapterMapper.tryFromNostrEvent(event) ?? chapter;
  }

  @override
  Future<ReviewEntity> publishReview({
    required ReviewEntity review,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.daoStreamReview,
      content: review.content,
      tags: _reviewMapper.toTags(review),
      signer: signer,
    );
    _localStore.upsertEvent(event);
    return _reviewMapper.tryFromNostrEvent(event) ?? review;
  }

  @override
  Future<ChapterCommentEntity> publishComment({
    required AddressableCoordinate rootAddress,
    required String content,
    required NostrSigner signer,
    String? parentEventId,
    String? parentAuthorPubKey,
    String? spoilerWarning,
  }) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(content, 'content', 'Comentário vazio.');
    }

    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.comment,
      content: trimmed,
      tags: _commentMapper.toTags(
        rootAddress: rootAddress,
        parentEventId: parentEventId,
        parentAuthorPubKey: parentAuthorPubKey,
        spoilerWarning: spoilerWarning,
      ),
      signer: signer,
    );
    _localStore.upsertEvent(event);
    final mapped = _commentMapper.tryFromNostrEvent(event);
    if (mapped == null) {
      throw StateError('Falha ao mapear comentário publicado.');
    }
    return mapped;
  }
}

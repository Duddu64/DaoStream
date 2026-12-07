import '../../core/nostr/nostr_parsers.dart';
import '../entities/chapter.dart';
import '../entities/chapter_comment.dart';
import '../entities/review.dart';
import '../entities/work.dart';
import '../services/nostr_signer.dart';

abstract interface class IWorkRepository {
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  });

  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  });

  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  });

  Stream<ReviewEntity> listenToReviews(AddressableCoordinate workCoordinate);

  ({double average, int count}) getRatingSummary(
    AddressableCoordinate workCoordinate,
  );

  Stream<ChapterCommentEntity> listenToComments(
    AddressableCoordinate rootAddress,
  );

  Future<WorkEntity> publishWork({
    required WorkEntity work,
    required NostrSigner signer,
  });

  Future<ChapterEntity> publishChapter({
    required ChapterEntity chapter,
    required NostrSigner signer,
  });

  Future<ReviewEntity> publishReview({
    required ReviewEntity review,
    required NostrSigner signer,
  });

  Future<ChapterCommentEntity> publishComment({
    required AddressableCoordinate rootAddress,
    required String content,
    required NostrSigner signer,
    String? parentEventId,
    String? parentAuthorPubKey,
    String? spoilerWarning,
  });
}

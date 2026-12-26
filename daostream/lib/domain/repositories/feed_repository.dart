import '../../core/nostr/nostr_parsers.dart';
import '../entities/moderation.dart';
import '../entities/post.dart';
import '../entities/work.dart';
import '../services/nostr_signer.dart';

abstract interface class IFeedRepository {
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  });

  Stream<PostEntity> listenToFollowingFeed({
    required List<String> authors,
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  });

  Stream<PostEntity> listenToThreadReplies(
    String rootEventId, {
    int limit = 100,
    MuteListEntity? activeMuteList,
  });

  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
    List<MediaAsset> media = const [],
    List<String> mentionedPubKeys = const [],
    String? quotedEventId,
    String? quotedAuthorPubKey,
    List<String> pollOptions = const [],
    DateTime? pollEndsAt,
  });

  Future<PostEntity> publishReply({
    required PostEntity parentPost,
    required String content,
    required NostrSigner signer,
    String? spoilerWarning,
  });
}

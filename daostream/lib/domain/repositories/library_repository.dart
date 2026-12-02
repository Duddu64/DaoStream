import '../../core/nostr/nostr_parsers.dart';
import '../entities/follow_list.dart';
import '../entities/moderation.dart';
import '../entities/reading_list.dart';
import '../entities/reading_progress.dart';
import '../entities/relay_status.dart';
import '../services/nostr_signer.dart';

abstract interface class ILibraryRepository {
  Stream<ReadingListEntity> listenToReadingLists(String ownerPubKey);

  Future<ReadingListEntity> saveReadingList({
    required ReadingListEntity list,
    required NostrSigner signer,
  });

  Stream<ReadingProgressEntity> listenToReadingProgress(NostrSigner signer);

  Future<void> saveReadingProgress({
    required ReadingProgressEntity progress,
    required NostrSigner signer,
  });

  Stream<MuteListEntity> listenToMuteList(String ownerPubKey);

  Future<void> saveMuteList({
    required MuteListEntity muteList,
    required NostrSigner signer,
  });

  Stream<RelayListEntity> listenToRelayList(String ownerPubKey);

  Future<void> saveRelayList({
    required List<RelayEntity> relays,
    required NostrSigner signer,
  });

  Stream<FollowListEntity> listenToFollowList(String ownerPubKey);

  Future<void> saveFollowList({
    required FollowListEntity followList,
    required NostrSigner signer,
  });

  Future<void> publishDeletion({
    required NostrSigner signer,
    List<String> eventIds = const [],
    List<AddressableCoordinate> coordinates = const [],
    List<int> kinds = const [],
    String reason = '',
  });

  Future<void> publishReport({
    required NostrSigner signer,
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
    String details = '',
  });
}

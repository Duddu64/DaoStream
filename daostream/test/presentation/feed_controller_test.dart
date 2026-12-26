import 'dart:async';

import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeFeedRepository implements IFeedRepository {
  final StreamController<PostEntity> controller;
  bool cancelled = false;

  _FakeFeedRepository(this.controller) {
    controller.onCancel = () {
      cancelled = true;
    };
  }

  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => controller.stream;

  @override
  Stream<PostEntity> listenToFollowingFeed({
    required List<String> authors,
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => controller.stream;

  @override
  Stream<PostEntity> listenToThreadReplies(
    String rootEventId, {
    int limit = 100,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

  @override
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
  }) async {}

  @override
  Future<PostEntity> publishReply({
    required PostEntity parentPost,
    required String content,
    required NostrSigner signer,
    String? spoilerWarning,
  }) async => parentPost;
}

void main() {
  group('ManhuaFeedNotifier', () {
    test('accumulates, deduplicates, sorts descending, and cancels on dispose', () async {
      final streamController = StreamController<PostEntity>();
      final fakeRepo = _FakeFeedRepository(streamController);

      final container = ProviderContainer(
        overrides: [
          feedRepositoryProvider.overrideWithValue(fakeRepo),
          feedInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 50),
          ),
          feedCoalesceWindowProvider.overrideWithValue(Duration.zero),
        ],
      );

      final sub = container.listen(manhuaFeedProvider, (_, _) {});

      final older = PostEntity(
        id: '1' * 64,
        authorPubKey: 'a' * 64,
        content: 'Mais antigo',
        createdAt: DateTime.utc(2026, 12, 1, 10, 0),
        tags: const [],
      );
      final newer = PostEntity(
        id: '2' * 64,
        authorPubKey: 'b' * 64,
        content: 'Mais recente',
        createdAt: DateTime.utc(2026, 12, 1, 11, 0),
        tags: const [],
      );

      streamController.add(older);
      await container.read(manhuaFeedProvider.future);

      streamController.add(newer);
      streamController.add(older); // duplicado
      await Future<void>.delayed(Duration.zero);

      final posts = container.read(manhuaFeedProvider).requireValue;
      expect(posts.map((p) => p.id).toList(), [newer.id, older.id]);

      sub.close();
      container.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(fakeRepo.cancelled, isTrue);
    });
  });
}

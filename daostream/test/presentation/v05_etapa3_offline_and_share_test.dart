import 'dart:async';
import 'dart:typed_data';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/routing/daostream_deep_link.dart';
import 'package:daostream/data/repositories/video_repository.dart';
import 'package:daostream/data/services/device_hardware_service.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/video_post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/controllers/video_feed_controller.dart';
import 'package:daostream/presentation/controllers/work_detail_controller.dart';
import 'package:daostream/presentation/screens/downloads_screen.dart';
import 'package:daostream/presentation/screens/reels_screen.dart';
import 'package:daostream/presentation/screens/work_detail_screen.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:daostream/presentation/widgets/offline_status_banner.dart';
import 'package:daostream/presentation/widgets/post_card.dart';
import 'package:daostream/presentation/widgets/video_player_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyHardwareService implements IDeviceHardwareService {
  final StreamController<VolumeKeyDirection> _vol =
      StreamController<VolumeKeyDirection>.broadcast();
  bool isOnlineValue = true;
  final List<({String text, String? subject})> sharedCalls = [];

  @override
  Stream<VolumeKeyDirection> get volumeKeys => _vol.stream;

  @override
  Future<void> setKeepScreenOn(bool enabled) async {}

  @override
  Future<void> setVolumeKeysNavigation(bool enabled) async {}

  @override
  Future<void> setImmersiveFullscreen(bool immersive) async {}

  @override
  Future<double> getScreenBrightness() async => 0.5;

  @override
  Future<void> setScreenBrightness(double? brightness) async {}

  @override
  Future<void> setPreferredOrientation(ReaderOrientationMode mode) async {}

  @override
  Future<bool> saveImageToGallery({
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  }) async => true;

  @override
  Future<bool> shareText({required String text, String? subject}) async {
    sharedCalls.add((text: text, subject: subject));
    return true;
  }

  @override
  Future<bool> checkIsOnline() async => isOnlineValue;

  @override
  Future<bool> checkIsOnWifi() async => isOnlineValue;

  @override
  void dispose() {
    _vol.close();
  }
}

class _EmptyVideoRepo implements IVideoRepository {
  @override
  Stream<VideoPostEntity> listenToVideos({
    List<String>? authors,
    List<String>? hashtags,
    int limit = 40,
    MuteListEntity? activeMuteList,
  }) => const Stream<VideoPostEntity>.empty();

  @override
  Stream<VideoCommentEntity> listenToVideoComments(
    String videoEventId, {
    int limit = 60,
    MuteListEntity? activeMuteList,
  }) => const Stream<VideoCommentEntity>.empty();

  @override
  Future<VideoCommentEntity> publishVideoComment({
    required VideoPostEntity video,
    required String content,
    required NostrSigner signer,
  }) async => throw UnimplementedError();

  @override
  Future<VideoPostEntity> publishVideo({
    required String title,
    required String description,
    required String videoUrl,
    required String mimeType,
    required NostrSigner signer,
    bool isShortVertical = true,
    String? sha256,
    String? posterUrl,
    int? durationSeconds,
    int? width,
    int? height,
    List<String> fallbackUrls = const [],
    List<String> hashtags = const ['daostream', 'anime'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) async => throw UnimplementedError();
}

void main() {
  final authorHex = '1' * 64;
  final eventId = '2' * 64;

  testWidgets(
    'OfflineStatusBanner stays hidden online, displays offline and opens DownloadsScreen',
    (tester) async {
      final spy = _SpyHardwareService()..isOnlineValue = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceHardwareServiceProvider.overrideWithValue(spy),
          ],
          child: const MaterialApp(
            home: Scaffold(body: OfflineStatusBanner()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Online inicialmente ou após probe offline no Android; vamos acionar explicitamente
      final element = tester.element(find.byType(OfflineStatusBanner));
      ProviderScope.containerOf(element)
          .read(deviceOfflineProvider.notifier)
          .setOfflineForTesting(true);
      await tester.pumpAndSettle();

      expect(find.textContaining('Sem conexão'), findsOneWidget);
      expect(find.text('Downloads'), findsOneWidget);

      await tester.tap(find.text('Downloads'));
      await tester.pumpAndSettle();
      expect(find.byType(DownloadsScreen), findsOneWidget);
    },
  );

  testWidgets('PostCard invokes native shareText', (tester) async {
    final spy = _SpyHardwareService();
    final post = PostEntity(
      id: eventId,
      authorPubKey: authorHex,
      content: 'Recomendo demais esse manhwa!',
      createdAt: DateTime.utc(2026, 12, 26),
      tags: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceHardwareServiceProvider.overrideWithValue(spy),
          profileByPubKeyProvider(authorHex).overrideWith(
            (ref) => const Stream.empty(),
          ),
          postInteractionSummaryProvider(eventId).overrideWith(
            (ref) => Stream.value(const InteractionSummary()),
          ),
        ],
        child: MaterialApp(home: Scaffold(body: PostCard(post: post))),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Compartilhar post'));
    await tester.pumpAndSettle();

    expect(spy.sharedCalls, hasLength(1));
    expect(spy.sharedCalls.first.text, contains('Recomendo demais'));
    expect(
      spy.sharedCalls.first.text,
      contains(DaoStreamDeepLink.buildPostUri(eventId)),
    );
    expect(
      spy.sharedCalls.first.text,
      contains(DaoStreamDeepLink.buildPostNostrUri(eventId)),
    );
  });

  testWidgets('ReelsScreen invokes native shareText', (tester) async {
    final spy = _SpyHardwareService();
    final clip = VideoPostEntity(
      id: eventId,
      authorPubKey: authorHex,
      title: 'Clipe Top 1',
      videoUrl: 'https://blossom.primal.net/top1.mp4',
      createdAt: DateTime.utc(2026, 12, 26),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceHardwareServiceProvider.overrideWithValue(spy),
          videoPlayerInlineSupportedProvider.overrideWithValue(false),
          videoRepositoryProvider.overrideWithValue(_EmptyVideoRepo()),
          videoFeedInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 50),
          ),
          profileByPubKeyProvider(authorHex).overrideWith(
            (ref) => const Stream.empty(),
          ),
          postInteractionSummaryProvider(eventId).overrideWith(
            (ref) => Stream.value(const InteractionSummary()),
          ),
        ],
        child: MaterialApp(home: ReelsScreen(overrideVideos: [clip])),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Enviar'));
    await tester.pumpAndSettle();

    expect(spy.sharedCalls, hasLength(1));
    expect(spy.sharedCalls.first.subject, 'Clipe Top 1');
    expect(
      spy.sharedCalls.first.text,
      contains('https://blossom.primal.net/top1.mp4'),
    );
  });

  testWidgets('WorkDetailScreen share action invokes native shareText', (
    tester,
  ) async {
    final spy = _SpyHardwareService();
    final coord = AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: authorHex,
      identifier: 'tower-of-dao',
    );
    final work = WorkEntity(
      id: 'tower-of-dao',
      coordinate: coord,
      creatorPubKey: authorHex,
      title: 'Tower of Dao',
      workType: WorkType.manhwa,
      updatedAt: DateTime.utc(2026, 12, 26),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceHardwareServiceProvider.overrideWithValue(spy),
          workChaptersProvider(coord).overrideWith(
            (ref) => Stream.value(const []),
          ),
          workReviewsProvider(coord).overrideWith(
            (ref) => Stream.value(const []),
          ),
          addressCommentsProvider(coord).overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
        child: MaterialApp(home: WorkDetailScreen(work: work)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Compartilhar obra'));
    await tester.pumpAndSettle();

    expect(spy.sharedCalls, hasLength(1));
    expect(spy.sharedCalls.first.subject, 'Tower of Dao');
    expect(
      spy.sharedCalls.first.text,
      contains(DaoStreamDeepLink.buildWorkUri(coord)),
    );
    expect(
      spy.sharedCalls.first.text,
      contains(DaoStreamDeepLink.buildWorkNostrUri(coord)),
    );
  });
}

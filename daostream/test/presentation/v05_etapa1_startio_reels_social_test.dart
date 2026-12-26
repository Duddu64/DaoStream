import 'package:dart_nostr/dart_nostr.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/repositories/video_repository.dart';
import 'package:daostream/data/services/sdk_ad_service.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/monetization.dart';
import 'package:daostream/domain/entities/video_post.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/monetization_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/controllers/video_feed_controller.dart';
import 'package:daostream/presentation/screens/reels_screen.dart';
import 'package:daostream/presentation/widgets/creator_clips_grid_tab.dart';
import 'package:daostream/presentation/widgets/double_tap_heart_overlay.dart';
import 'package:daostream/presentation/widgets/video_player_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemPersistence implements ICachePersistence {
  String? _raw;
  @override
  Future<void> deleteSnapshot() async => _raw = null;
  @override
  Future<String?> readSnapshot() async => _raw;
  @override
  Future<int> snapshotSizeBytes() async => _raw?.length ?? 0;
  @override
  Future<void> writeSnapshot(String content) async => _raw = content;
}

class _FakeSigner implements NostrSigner {
  final String pubkey;
  _FakeSigner(this.pubkey);

  @override
  Future<String> getPublicKey() async => pubkey;

  @override
  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  }) async => NostrEvent(
    id: 'c' * 64,
    kind: kind,
    content: content,
    sig: 'd' * 128,
    pubkey: pubkey,
    createdAt: createdAt ?? DateTime.utc(2026, 12, 26),
    tags: tags,
  );

  @override
  Future<String> nip44Encrypt(String recipientPubKeyHex, String plaintext) async =>
      plaintext;

  @override
  Future<String> nip44Decrypt(String senderPubKeyHex, String ciphertext) async =>
      ciphertext;
}

class _StaticAuth extends AuthController {
  final AuthSessionState _state;
  _StaticAuth(this._state);
  @override
  Future<AuthSessionState> build() async => _state;
}

class _SpySdkAdapter implements ISdkAdAdapter {
  int preloadCalls = 0;

  @override
  SdkAdProviderType get providerType => SdkAdProviderType.startio;
  @override
  bool get isSupportedOnPlatform => true;
  @override
  bool get isConfigured => true;
  @override
  Future<void> configure({required bool testMode}) async {}
  @override
  Widget? buildBannerWidget({
    required String placementTag,
    VoidCallback? onImpression,
    VoidCallback? onClick,
  }) => null;
  @override
  Future<bool> showInterstitial({required String placementTag}) async => true;
  @override
  Future<bool> preloadRewardedVideo({required String placementTag}) async {
    preloadCalls++;
    return true;
  }

  @override
  Future<bool> showRewardedVideo({required String placementTag}) async => true;
}

class _PresetMonetizationController extends MonetizationController {
  final MonetizationState _initial;
  _PresetMonetizationController(this._initial);
  @override
  MonetizationState build() => _initial;
}

class _FakeVideoRepo implements IVideoRepository {
  final List<VideoPostEntity> videos;
  final List<VideoCommentEntity> comments;
  final List<String> publishedCommentBodies = <String>[];

  _FakeVideoRepo({this.videos = const [], this.comments = const []});

  @override
  Stream<VideoPostEntity> listenToVideos({
    List<String>? authors,
    List<String>? hashtags,
    int limit = 40,
    MuteListEntity? activeMuteList,
  }) async* {
    for (final v in videos) {
      if (authors != null &&
          authors.isNotEmpty &&
          !authors.contains(v.authorPubKey.toLowerCase())) {
        continue;
      }
      yield v;
    }
  }

  @override
  Stream<VideoCommentEntity> listenToVideoComments(
    String videoEventId, {
    int limit = 60,
    MuteListEntity? activeMuteList,
  }) async* {
    for (final c in comments) {
      if (c.videoEventId == videoEventId) yield c;
    }
  }

  @override
  Future<VideoCommentEntity> publishVideoComment({
    required VideoPostEntity video,
    required String content,
    required NostrSigner signer,
  }) async {
    publishedCommentBodies.add(content.trim());
    return VideoCommentEntity(
      id: '7' * 64,
      videoEventId: video.id,
      authorPubKey: await signer.getPublicKey(),
      content: content.trim(),
      createdAt: DateTime.utc(2026, 12, 26, 12, 5),
    );
  }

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
  final clipId1 = '2' * 64;
  final clipId2 = '3' * 64;

  group('Start.io remote test_mode & Rewarded preload', () {
    test('SdkAdsRemoteConfig parses test_mode accurately', () {
      final cfg = SdkAdsRemoteConfig.fromJson({
        'provider': 'startio',
        'test_mode': true,
        'interstitial_cooldown_min': 5,
        'chapters_per_interstitial': 2,
        'rewarded_ad_free_minutes': 90,
      });
      expect(cfg.provider, SdkAdProviderType.startio);
      expect(cfg.testMode, isTrue);
      expect(cfg.interstitialCooldownMin, 5);
      expect(cfg.chaptersPerInterstitial, 2);
      expect(cfg.rewardedAdFreeMinutes, 90);
    });

    test(
      'preloadRewardedVideoIfEligible respects LGPD consent and Free tier',
      () async {
        final adapter = _SpySdkAdapter();
        final container = ProviderContainer(
          overrides: [
            sdkAdAdapterProvider.overrideWithValue(adapter),
            appPreferencesPersistenceProvider.overrideWithValue(
              _MemPersistence(),
            ),
            monetizationControllerProvider.overrideWith(
              () => _PresetMonetizationController(
                const MonetizationState(
                  entitlement: UserEntitlement(
                    tier: PlanTier.free,
                    adsEnabled: true,
                  ),
                  sdkAds: SdkAdsRemoteConfig(
                    provider: SdkAdProviderType.startio,
                    testMode: true,
                  ),
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Sem aceite LGPD -> não pré-carrega
        expect(
          await container
              .read(monetizationControllerProvider.notifier)
              .preloadRewardedVideoIfEligible(),
          isFalse,
        );
        expect(adapter.preloadCalls, 0);

        // Com aceite LGPD -> pré-carrega normalmente
        await container
            .read(appPreferencesProvider.notifier)
            .acceptLegalPolicies();
        expect(
          await container
              .read(monetizationControllerProvider.notifier)
              .preloadRewardedVideoIfEligible(),
          isTrue,
        );
        expect(adapter.preloadCalls, 1);
      },
    );
  });

  group('DoubleTapHeartOverlay, Reels NIP-22 Comments & CreatorClipsGridTab', () {
    testWidgets('DoubleTapHeartOverlay triggers callback on double tap', (
      tester,
    ) async {
      var tapCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: DoubleTapHeartOverlay(
                onDoubleTap: () => tapCount++,
                child: const SizedBox(
                  width: 200,
                  height: 200,
                  child: ColoredBox(color: Colors.blueGrey),
                ),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byType(DoubleTapHeartOverlay));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 200));

      expect(tapCount, 1);
      await tester.pumpAndSettle();
    });

    testWidgets(
      'ReelsScreen opens NIP-22 comments drawer and publishes new comment',
      (tester) async {
        final clip = VideoPostEntity(
          id: clipId1,
          kind: NostrKinds.shortVideo,
          authorPubKey: authorHex,
          title: 'Clipe Solo Murim',
          videoUrl: 'https://blossom.primal.net/murim.mp4',
          createdAt: DateTime.utc(2026, 12, 26),
        );
        final existingComment = VideoCommentEntity(
          id: '4' * 64,
          videoEventId: clipId1,
          authorPubKey: authorHex,
          content: 'Cena absurda!',
          createdAt: DateTime.utc(2026, 12, 26, 11),
        );
        final repo = _FakeVideoRepo(
          videos: [clip],
          comments: [existingComment],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoPlayerInlineSupportedProvider.overrideWithValue(false),
              videoRepositoryProvider.overrideWithValue(repo),
              videoFeedInitialTimeoutProvider.overrideWithValue(
                const Duration(milliseconds: 50),
              ),
              authControllerProvider.overrideWith(
                () => _StaticAuth(
                  AuthSessionState(
                    pubKeyHex: authorHex,
                    signer: _FakeSigner(authorHex),
                    source: SignerSource.localVault,
                  ),
                ),
              ),
              profileByPubKeyProvider(authorHex).overrideWith(
                (ref) => const Stream.empty(),
              ),
              postInteractionSummaryProvider(clipId1).overrideWith(
                (ref) => Stream.value(const InteractionSummary()),
              ),
            ],
            child: const MaterialApp(home: ReelsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Comentar'), findsOneWidget);
        await tester.tap(find.text('Comentar'));
        await tester.pumpAndSettle();

        expect(find.text('Cena absurda!'), findsOneWidget);
        expect(find.text('Comentários (1)'), findsOneWidget);

        await tester.enterText(
          find.byType(TextField),
          'Qual o capítulo dessa cena?',
        );
        await tester.tap(find.byTooltip('Enviar comentário'));
        await tester.pumpAndSettle();

        expect(repo.publishedCommentBodies, ['Qual o capítulo dessa cena?']);
        expect(find.text('Qual o capítulo dessa cena?'), findsOneWidget);
        expect(find.text('Comentários (2)'), findsOneWidget);
      },
    );

    testWidgets(
      'CreatorClipsGridTab renders user clips and opens ReelsScreen on selected clip',
      (tester) async {
        final clip1 = VideoPostEntity(
          id: clipId1,
          authorPubKey: authorHex,
          title: 'Clipe Um',
          videoUrl: 'https://blossom.primal.net/c1.mp4',
          durationSeconds: 18,
          createdAt: DateTime.utc(2026, 12, 26, 10),
        );
        final clip2 = VideoPostEntity(
          id: clipId2,
          authorPubKey: authorHex,
          title: 'Clipe Dois',
          videoUrl: 'https://blossom.primal.net/c2.mp4',
          durationSeconds: 45,
          createdAt: DateTime.utc(2026, 12, 26, 12),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoPlayerInlineSupportedProvider.overrideWithValue(false),
              videoRepositoryProvider.overrideWithValue(
                _FakeVideoRepo(videos: [clip1, clip2]),
              ),
              profileByPubKeyProvider(authorHex).overrideWith(
                (ref) => const Stream.empty(),
              ),
              postInteractionSummaryProvider(clipId1).overrideWith(
                (ref) => Stream.value(const InteractionSummary()),
              ),
              postInteractionSummaryProvider(clipId2).overrideWith(
                (ref) => Stream.value(const InteractionSummary()),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: CreatorClipsGridTab(
                  pubKeyHex: authorHex,
                  isOwnProfile: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Clipe Um'), findsOneWidget);
        expect(find.text('Clipe Dois'), findsOneWidget);
        expect(find.text('0:45'), findsOneWidget);

        await tester.tap(find.text('Clipe Um'));
        await tester.pumpAndSettle();

        // Abriu o ReelsScreen posicionado diretamente no Clipe Um
        expect(find.byType(ReelsScreen), findsOneWidget);
        expect(find.text('Clipe Um'), findsOneWidget);
      },
    );
  });
}

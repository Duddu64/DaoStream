import 'dart:async';
import 'dart:typed_data';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/repositories/video_repository.dart';
import 'package:daostream/data/services/device_hardware_service.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/video_post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/controllers/video_feed_controller.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/screens/reels_screen.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:daostream/presentation/widgets/video_player_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDeviceHardwareService implements IDeviceHardwareService {
  final StreamController<VolumeKeyDirection> controller =
      StreamController<VolumeKeyDirection>.broadcast();

  final List<bool> keepScreenOnCalls = <bool>[];
  final List<bool> volumeNavCalls = <bool>[];
  final List<bool> immersiveCalls = <bool>[];

  @override
  Stream<VolumeKeyDirection> get volumeKeys => controller.stream;

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    keepScreenOnCalls.add(enabled);
  }

  @override
  Future<void> setVolumeKeysNavigation(bool enabled) async {
    volumeNavCalls.add(enabled);
  }

  @override
  Future<void> setImmersiveFullscreen(bool immersive) async {
    immersiveCalls.add(immersive);
  }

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
  Future<bool> shareText({required String text, String? subject}) async => true;

  @override
  Future<bool> checkIsOnline() async => true;

  @override
  Future<bool> checkIsOnWifi() async => true;

  @override
  void dispose() {
    controller.close();
  }
}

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
  final creatorHex = '1' * 64;
  final workCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: creatorHex,
    identifier: 'murim-test',
  );
  final chapterCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamChapter,
    pubkey: creatorHex,
    identifier: 'murim-test-ch-1',
  );

  test(
    'ReaderExtraPreferences persists immersiveFullscreen, keepScreenOn and volumeKeysNavigation',
    () {
      const defaults = ReaderExtraPreferences();
      expect(defaults.immersiveFullscreen, isTrue);
      expect(defaults.keepScreenOn, isTrue);
      expect(defaults.volumeKeysNavigation, isTrue);

      final custom = defaults.copyWith(
        immersiveFullscreen: false,
        keepScreenOn: false,
        volumeKeysNavigation: false,
      );
      final restored = ReaderExtraPreferences.fromJson(custom.toJson());
      expect(restored.immersiveFullscreen, isFalse);
      expect(restored.keepScreenOn, isFalse);
      expect(restored.volumeKeysNavigation, isFalse);
    },
  );

  testWidgets(
    'ReaderScreen activates wakelock/volume keys, navigates on volume down/up and cleans up on dispose',
    (tester) async {
      final hardware = _FakeDeviceHardwareService();
      final work = WorkEntity(
        id: 'murim-test',
        coordinate: workCoord,
        creatorPubKey: creatorHex,
        title: 'Murim Test',
        readingDirection: ReadingDirection.ltr,
        updatedAt: DateTime.utc(2026, 12, 26),
      );
      final chapter = ChapterEntity(
        id: 'murim-test-ch-1',
        coordinate: chapterCoord,
        workCoordinate: workCoord,
        publisherPubKey: creatorHex,
        chapterNumberRaw: '1',
        chapterNumber: 1,
        title: 'Primeiro Capítulo',
        publishedAt: DateTime.utc(2026, 12, 26),
        pages: const [
          MediaAsset(url: 'https://blossom.primal.net/p1.jpg'),
          MediaAsset(url: 'https://blossom.primal.net/p2.jpg'),
          MediaAsset(url: 'https://blossom.primal.net/p3.jpg'),
          MediaAsset(url: 'https://blossom.primal.net/p4.jpg'),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceHardwareServiceProvider.overrideWithValue(hardware),
            appPreferencesPersistenceProvider.overrideWithValue(
              _MemPersistence(),
            ),
          ],
          child: MaterialApp(
            home: ReaderScreen(work: work, chapter: chapter),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(hardware.keepScreenOnCalls, contains(true));
      expect(hardware.volumeNavCalls, contains(true));
      // HUD inicia visível -> modo imersivo começa false
      expect(hardware.immersiveCalls.last, isFalse);
      expect(find.text('1/4'), findsOneWidget);

      // Volume Down avança para página 2
      hardware.controller.add(VolumeKeyDirection.down);
      await tester.pumpAndSettle();
      expect(find.text('2/4'), findsOneWidget);

      // Volume Up retorna para página 1
      hardware.controller.add(VolumeKeyDirection.up);
      await tester.pumpAndSettle();
      expect(find.text('1/4'), findsOneWidget);

      // Toque no centro recolhe o HUD e ativa immersiveFullscreen (aguarda arena de double-tap)
      final center = tester.getCenter(find.byType(ReaderScreen));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(hardware.immersiveCalls.last, isTrue);

      // Ao sair do ReaderScreen, restaura wakelock, volume keys e system UI
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      expect(hardware.keepScreenOnCalls.last, isFalse);
      expect(hardware.volumeNavCalls.last, isFalse);
      expect(hardware.immersiveCalls.last, isFalse);
    },
  );

  testWidgets('ReelsScreen enables keepScreenOn + immersiveFullscreen and restores on dispose', (
    tester,
  ) async {
    final hardware = _FakeDeviceHardwareService();
    final clipId = '9' * 64;
    final clip = VideoPostEntity(
      id: clipId,
      authorPubKey: creatorHex,
      title: 'Clipe Imersivo',
      videoUrl: 'https://blossom.primal.net/clip.mp4',
      createdAt: DateTime.utc(2026, 12, 26),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceHardwareServiceProvider.overrideWithValue(hardware),
          videoPlayerInlineSupportedProvider.overrideWithValue(false),
          videoRepositoryProvider.overrideWithValue(_EmptyVideoRepo()),
          videoFeedInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 50),
          ),
          profileByPubKeyProvider(creatorHex).overrideWith(
            (ref) => const Stream.empty(),
          ),
          postInteractionSummaryProvider(clipId).overrideWith(
            (ref) => Stream.value(const InteractionSummary()),
          ),
        ],
        child: MaterialApp(home: ReelsScreen(overrideVideos: [clip])),
      ),
    );
    await tester.pumpAndSettle();

    expect(hardware.keepScreenOnCalls, [true]);
    expect(hardware.immersiveCalls, [true]);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
    expect(hardware.keepScreenOnCalls.last, isFalse);
    expect(hardware.immersiveCalls.last, isFalse);
  });
}

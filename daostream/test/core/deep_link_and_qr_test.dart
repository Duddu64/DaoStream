import 'dart:async';
import 'dart:typed_data';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/core/routing/daostream_deep_link.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/services/deep_link_service.dart';
import 'package:daostream/data/services/device_hardware_service.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/screens/app_shell.dart';
import 'package:daostream/presentation/screens/user_profile_screen.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:daostream/presentation/widgets/qr_code_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDeepLinkService implements IDeepLinkService {
  final String? initial;
  final StreamController<String> controller =
      StreamController<String>.broadcast();
  bool initialConsumed = false;

  _FakeDeepLinkService({this.initial});

  @override
  Stream<String> get links => controller.stream;

  @override
  Future<String?> getInitialLink() async {
    if (initialConsumed) return null;
    initialConsumed = true;
    return initial;
  }

  @override
  void dispose() {
    controller.close();
  }
}

class _SpyDeviceService implements IDeviceHardwareService {
  String? lastSharedText;
  String? lastSharedSubject;

  @override
  Stream<VolumeKeyDirection> get volumeKeys =>
      const Stream<VolumeKeyDirection>.empty();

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
    lastSharedText = text;
    lastSharedSubject = subject;
    return true;
  }

  @override
  Future<bool> checkIsOnline() async => true;

  @override
  Future<bool> checkIsOnWifi() async => true;

  @override
  void dispose() {}
}

class _EmptyFeedRepo implements IFeedRepository {
  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

  @override
  Stream<PostEntity> listenToFollowingFeed({
    required List<String> authors,
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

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
  }) async => throw UnimplementedError();
}

void main() {
  const pubkey =
      '6c016bf48f3e70a631d38986bf6ee6dbdc6a519e08cecb84360456496cbd8b9d';
  const eventId =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const workCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: pubkey,
    identifier: 'solo-leveling-pt',
  );

  group('Nip19Codec & DaoStreamDeepLink', () {
    test('round-trips npub, note, naddr and nevent faithfully', () {
      final npub = Nip19Codec.encodeNpub(pubkey);
      expect(npub, startsWith('npub1'));
      final decodedNpub = Nip19Codec.tryDecode(npub!);
      expect(decodedNpub?.prefix, 'npub');
      expect(decodedNpub?.pubKeyHex, pubkey);

      final note = Nip19Codec.encodeNote(eventId);
      expect(note, startsWith('note1'));
      final decodedNote = Nip19Codec.tryDecode(note!);
      expect(decodedNote?.prefix, 'note');
      expect(decodedNote?.eventIdHex, eventId);

      final naddr = Nip19Codec.encodeNaddr(
        workCoord,
        relays: const ['wss://relay.primal.net'],
      );
      expect(naddr, startsWith('naddr1'));
      final decodedNaddr = Nip19Codec.tryDecode(naddr!);
      expect(decodedNaddr?.prefix, 'naddr');
      expect(decodedNaddr?.coordinate, workCoord);
      expect(decodedNaddr?.relays, contains('wss://relay.primal.net'));

      final nevent = Nip19Codec.encodeNevent(
        eventIdHex: eventId,
        authorPubKeyHex: pubkey,
        kind: NostrKinds.shortVideo,
      );
      expect(nevent, startsWith('nevent1'));
      final decodedNevent = Nip19Codec.tryDecode(nevent!);
      expect(decodedNevent?.prefix, 'nevent');
      expect(decodedNevent?.eventIdHex, eventId);
      expect(decodedNevent?.pubKeyHex, pubkey);
      expect(decodedNevent?.kind, NostrKinds.shortVideo);
    });

    test('parses daostream:// and nostr: links across all entity types', () {
      // Profile
      final profileDao = DaoStreamDeepLink.buildProfileUri(pubkey);
      final parsedProfile = DaoStreamDeepLink.tryParse(profileDao);
      expect(parsedProfile?.type, DaoStreamDeepLinkType.profile);
      expect(parsedProfile?.pubKeyHex, pubkey);

      final parsedNostrProfile = DaoStreamDeepLink.tryParse(
        DaoStreamDeepLink.buildProfileNostrUri(pubkey),
      );
      expect(parsedNostrProfile?.type, DaoStreamDeepLinkType.profile);
      expect(parsedNostrProfile?.pubKeyHex, pubkey);

      // Work (daostream://work/naddr1... + legacy 35001:pubkey:d)
      final workDao = DaoStreamDeepLink.buildWorkUri(workCoord);
      final parsedWork = DaoStreamDeepLink.tryParse(workDao);
      expect(parsedWork?.type, DaoStreamDeepLinkType.work);
      expect(parsedWork?.workCoordinate, workCoord);

      final parsedWorkLegacy = DaoStreamDeepLink.tryParse(
        'nostr:${workCoord.toTagValue()}',
      );
      expect(parsedWorkLegacy?.type, DaoStreamDeepLinkType.work);
      expect(parsedWorkLegacy?.workCoordinate, workCoord);

      // Post & Clip
      final postLink = DaoStreamDeepLink.tryParse(
        DaoStreamDeepLink.buildPostUri(eventId),
      );
      expect(postLink?.type, DaoStreamDeepLinkType.post);
      expect(postLink?.eventIdHex, eventId);

      final clipLink = DaoStreamDeepLink.tryParse(
        DaoStreamDeepLink.buildClipUri(eventId),
      );
      expect(clipLink?.type, DaoStreamDeepLinkType.clip);
      expect(clipLink?.eventIdHex, eventId);

      // Video nevent automatically routes to clip
      final videoNevent = Nip19Codec.encodeNevent(
        eventIdHex: eventId,
        kind: NostrKinds.shortVideo,
      )!;
      final parsedVideoNevent = DaoStreamDeepLink.tryParse('nostr:$videoNevent');
      expect(parsedVideoNevent?.type, DaoStreamDeepLinkType.clip);
      expect(parsedVideoNevent?.eventIdHex, eventId);

      // Invalid strings return null safely
      expect(DaoStreamDeepLink.tryParse(''), isNull);
      expect(DaoStreamDeepLink.tryParse('https://example.com'), isNull);
      expect(DaoStreamDeepLink.tryParse('daostream://unknown/xyz'), isNull);
    });
  });

  group('QR Code & AppShell Deep Link routing', () {
    testWidgets(
      'AppShell consumes initial daostream://profile link and opens UserProfileScreen',
      (tester) async {
        final fakeDeepLinks = _FakeDeepLinkService(
          initial: DaoStreamDeepLink.buildProfileUri(pubkey),
        );
        addTearDown(fakeDeepLinks.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deepLinkServiceProvider.overrideWithValue(fakeDeepLinks),
              feedRepositoryProvider.overrideWithValue(_EmptyFeedRepo()),
              feedInitialTimeoutProvider.overrideWithValue(
                const Duration(milliseconds: 20),
              ),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
            ],
            child: const MaterialApp(
              locale: Locale('pt'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AppShell(),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.byType(UserProfileScreen), findsOneWidget);
      },
    );

    testWidgets(
      'showWorkQrSheet renders DaoQrCodeView, toggles NIP-19 mode and shares native link',
      (tester) async {
        final spyDevice = _SpyDeviceService();
        addTearDown(spyDevice.dispose);

        final work = WorkEntity(
          id: eventId,
          coordinate: workCoord,
          creatorPubKey: pubkey,
          title: 'Solo Leveling',
          summary: 'Sinopse',
          workType: WorkType.manhwa,
          readingDirection: ReadingDirection.vertical,
          status: WorkStatus.ongoing,
          cover: const MediaAsset(url: 'https://blossom.primal.net/cover.jpg'),
          updatedAt: DateTime.utc(2026, 12, 26),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deviceHardwareServiceProvider.overrideWithValue(spyDevice),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => Center(
                    child: ElevatedButton(
                      onPressed: () =>
                          showWorkQrSheet(context, ref, work: work),
                      child: const Text('Abrir QR'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir QR'));
        await tester.pumpAndSettle();

        expect(find.byType(DaoQrCodeView), findsOneWidget);
        expect(find.text('Solo Leveling'), findsOneWidget);
        expect(find.textContaining('daostream://work/naddr1'), findsOneWidget);

        // Alternar para NOSTR NIP-19
        await tester.tap(find.text('NOSTR NIP-19'));
        await tester.pumpAndSettle();
        expect(find.textContaining('nostr:naddr1'), findsOneWidget);

        // Compartilhar
        await tester.tap(find.text('Compartilhar'));
        await tester.pump();
        expect(spyDevice.lastSharedText, contains('daostream://work/naddr1'));
        expect(spyDevice.lastSharedText, contains('nostr:naddr1'));
      },
    );
  });
}

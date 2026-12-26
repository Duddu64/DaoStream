import 'dart:async';
import 'dart:typed_data';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/mappers/video_post_mapper.dart';
import 'package:daostream/data/repositories/video_repository.dart';
import 'package:daostream/data/services/local_file_reader.dart';
import 'package:daostream/domain/entities/interaction.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/tag.dart';
import 'package:daostream/domain/entities/video_post.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/interaction_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/controllers/video_feed_controller.dart';
import 'package:daostream/presentation/screens/publish_video_screen.dart';
import 'package:daostream/presentation/screens/reels_screen.dart';
import 'package:daostream/presentation/widgets/post_card.dart';
import 'package:daostream/presentation/widgets/video_player_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeVideoRepository implements IVideoRepository {
  final List<VideoPostEntity> videos;
  VideoPostEntity? lastPublished;

  _FakeVideoRepository(this.videos);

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
  }) => const Stream<VideoCommentEntity>.empty();

  @override
  Future<VideoCommentEntity> publishVideoComment({
    required VideoPostEntity video,
    required String content,
    required NostrSigner signer,
  }) async {
    return VideoCommentEntity(
      id: '8' * 64,
      videoEventId: video.id,
      authorPubKey: await signer.getPublicKey(),
      content: content.trim(),
      createdAt: DateTime.utc(2026, 12, 26),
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
  }) async {
    final created = VideoPostEntity(
      id: '9' * 64,
      kind: isShortVertical ? NostrKinds.shortVideo : NostrKinds.video,
      authorPubKey: await signer.getPublicKey(),
      title: title,
      description: description,
      videoUrl: videoUrl,
      mimeType: mimeType,
      sha256: sha256,
      posterUrl: posterUrl,
      durationSeconds: durationSeconds,
      width: width,
      height: height,
      fallbackUrls: fallbackUrls,
      tags: hashtags.map((t) => TagEntity(id: t, name: t)).toList(),
      referencedWorkCoordinate: referencedWork,
      spoilerWarning: spoilerWarning,
      createdAt: DateTime.utc(2026, 12, 22, 18),
    );
    lastPublished = created;
    return created;
  }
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
  }) async {
    return NostrEvent(
      id: 'a' * 64,
      kind: kind,
      content: content,
      sig: 'b' * 128,
      pubkey: pubkey,
      createdAt: createdAt ?? DateTime.utc(2026, 12, 22),
      tags: tags,
    );
  }

  @override
  Future<String> nip44Encrypt(String recipientPubKeyHex, String plaintext) async =>
      plaintext;

  @override
  Future<String> nip44Decrypt(String senderPubKeyHex, String ciphertext) async =>
      ciphertext;
}

class _MemoryCachePersistence implements ICachePersistence {
  String? _data;

  @override
  Future<void> deleteSnapshot() async => _data = null;

  @override
  Future<String?> readSnapshot() async => _data;

  @override
  Future<int> snapshotSizeBytes() async => _data?.length ?? 0;

  @override
  Future<void> writeSnapshot(String content) async => _data = content;
}

class _StaticAuthController extends AuthController {
  final AuthSessionState _session;
  _StaticAuthController(this._session);

  @override
  Future<AuthSessionState> build() async => _session;
}

void main() {
  final authorHex = '1' * 64;
  final mutedAuthorHex = '2' * 64;
  final eventId1 = '3' * 64;
  final eventId2 = '4' * 64;
  final shaHex = '5' * 64;

  group('Validação de vídeo (magic bytes & limite 25 MB)', () {
    test('detecta MP4 (ftypisom) e WebM (EBML), rejeita AVIF e bytes inválidos', () {
      final mp4Bytes = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x18,
        0x66, 0x74, 0x79, 0x70, // ftyp
        0x69, 0x73, 0x6F, 0x6D, // isom
        0x00, 0x00, 0x02, 0x00,
      ]);
      final webmBytes = Uint8List.fromList([
        0x1A, 0x45, 0xDF, 0xA3,
        0x01, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x1F,
      ]);
      final avifBytes = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x18,
        0x66, 0x74, 0x79, 0x70, // ftyp
        0x61, 0x76, 0x69, 0x66, // avif
      ]);
      final garbage = Uint8List.fromList(List<int>.filled(16, 0x41));

      expect(detectVideoMimeFromBytes(mp4Bytes), 'video/mp4');
      expect(detectVideoMimeFromBytes(webmBytes), 'video/webm');
      expect(detectVideoMimeFromBytes(avifBytes), isNull);
      expect(detectVideoMimeFromBytes(garbage), isNull);

      final payload = validateVideoBytes(mp4Bytes, fileName: 'clip.mp4');
      expect(payload.mimeType, 'video/mp4');
      expect(payload.fileName, 'clip.mp4');

      expect(
        () => validateVideoBytes(
          mp4Bytes,
          fileName: 'huge.mp4',
          maxBytes: 10,
        ),
        throwsRangeError,
      );
      expect(
        () => validateVideoBytes(avifBytes, fileName: 'not_video.avif'),
        throwsFormatException,
      );
    });
  });

  group('VideoPostMapper (NIP-71 kind: 22 / kind: 21)', () {
    test('round-trip completo de imeta, thumb, duration, dim, obra e spoiler', () {
      final mapper = VideoPostMapper();
      final coord = AddressableCoordinate(
        kind: NostrKinds.daoStreamWork,
        pubkey: authorHex,
        identifier: 'solo-murim',
      );

      final tags = mapper.buildPublishTags(
        title: 'Luta épica do cap. 50',
        videoUrl: 'https://blossom.primal.net/$shaHex.mp4',
        mimeType: 'video/mp4',
        sha256: shaHex,
        posterUrl: 'https://blossom.primal.net/poster.jpg',
        durationSeconds: 42,
        width: 1080,
        height: 1920,
        fallbackUrls: const ['https://cdn.satellite.earth/fallback.mp4'],
        hashtags: const ['#Murim', 'anime', 'murim'],
        referencedWork: coord,
        spoilerWarning: 'Spoiler do arco final',
      );

      final event = NostrEvent(
        id: eventId1,
        kind: NostrKinds.shortVideo,
        content: 'Animação absurda desse quadro!',
        sig: 'f' * 128,
        pubkey: authorHex,
        createdAt: DateTime.utc(2026, 12, 22, 15, 30),
        tags: tags,
      );

      final parsed = mapper.tryFromNostrEvent(event);
      expect(parsed, isNotNull);
      expect(parsed!.kind, NostrKinds.shortVideo);
      expect(parsed.isShortVertical, isTrue);
      expect(parsed.title, 'Luta épica do cap. 50');
      expect(parsed.description, 'Animação absurda desse quadro!');
      expect(parsed.videoUrl, 'https://blossom.primal.net/$shaHex.mp4');
      expect(parsed.mimeType, 'video/mp4');
      expect(parsed.sha256, shaHex);
      expect(parsed.posterUrl, 'https://blossom.primal.net/poster.jpg');
      expect(parsed.durationSeconds, 42);
      expect(parsed.formattedDuration, '0:42');
      expect(parsed.width, 1080);
      expect(parsed.height, 1920);
      expect(parsed.fallbackUrls, ['https://cdn.satellite.earth/fallback.mp4']);
      expect(parsed.referencedWorkCoordinate?.identifier, 'solo-murim');
      expect(parsed.spoilerWarning, 'Spoiler do arco final');
      expect(parsed.tags.map((t) => t.name).toList(), ['murim', 'anime']);
    });
  });

  group('Preferências e VideoFeedNotifier', () {
    test('AppPreferencesData persiste videoAutoplayMode corretamente', () {
      const base = AppPreferencesData();
      expect(base.videoAutoplayMode, 'wifi');

      final updated = base.copyWith(videoAutoplayMode: 'off');
      final decoded = AppPreferencesData.fromJson(updated.toJson());
      expect(decoded.videoAutoplayMode, 'off');
    });

    test('VideoFeedNotifier filtra autores silenciados e mutedWords', () async {
      final goodVideo = VideoPostEntity(
        id: eventId1,
        authorPubKey: authorHex,
        title: 'Clipe de Manhwa incrível',
        videoUrl: 'https://blossom.primal.net/ok.mp4',
        createdAt: DateTime.utc(2026, 12, 22, 16),
      );
      final mutedAuthorVideo = VideoPostEntity(
        id: eventId2,
        authorPubKey: mutedAuthorHex,
        title: 'Clipe de autor silenciado',
        videoUrl: 'https://blossom.primal.net/muted.mp4',
        createdAt: DateTime.utc(2026, 12, 22, 17),
      );
      final mutedWordVideo = VideoPostEntity(
        id: '6' * 64,
        authorPubKey: authorHex,
        title: 'Promoção de spam bloqueado',
        videoUrl: 'https://blossom.primal.net/spam.mp4',
        createdAt: DateTime.utc(2026, 12, 22, 18),
      );

      final container = ProviderContainer(
        overrides: [
          videoRepositoryProvider.overrideWithValue(
            _FakeVideoRepository([goodVideo, mutedAuthorVideo, mutedWordVideo]),
          ),
          videoFeedInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 50),
          ),
          appPreferencesPersistenceProvider.overrideWithValue(
            _MemoryCachePersistence(),
          ),
        ],
      );
      addTearDown(container.dispose);

      container.read(mutedPubKeysProvider.notifier).mutePubKey(mutedAuthorHex);
      await container.read(appPreferencesProvider.notifier).addMutedWord('spam');

      final result = await container.read(videoFeedProvider.future);
      expect(result.map((v) => v.id).toList(), [eventId1]);
    });
  });

  group('Widgets S2 (PublishVideoScreen, ReelsScreen e PostCard com vídeo)', () {
    testWidgets(
      'PublishVideoScreen exige checkbox das Diretrizes e publica via URL HTTPS',
      (tester) async {
        final fakeRepo = _FakeVideoRepository(const []);
        final signer = _FakeSigner(authorHex);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoRepositoryProvider.overrideWithValue(fakeRepo),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
              authControllerProvider.overrideWith(
                () => _StaticAuthController(
                  AuthSessionState(
                    pubKeyHex: authorHex,
                    signer: signer,
                    source: SignerSource.localVault,
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: PublishVideoScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(
            TextFormField,
            'Ou URL HTTPS direta do vídeo (opcional)',
          ),
          'https://blossom.primal.net/review.mp4',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Título do clipe / vídeo *'),
          'Review de Murim',
        );

        final publishBtn = find.text('Publicar vídeo (NIP-71)');
        await tester.scrollUntilVisible(
          publishBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(publishBtn);
        await tester.pumpAndSettle();

        // Bloqueado sem aceitar diretrizes
        expect(fakeRepo.lastPublished, isNull);
        expect(
          find.textContaining('Diretrizes da Comunidade'),
          findsWidgets,
        );

        // Limpa o SnackBar antes de tentar novamente para não obstruir o botão
        ScaffoldMessenger.of(tester.element(publishBtn)).clearSnackBars();
        await tester.pumpAndSettle();

        // Aceita diretrizes e publica
        final checkbox = find.byType(CheckboxListTile);
        await tester.ensureVisible(checkbox);
        await tester.tap(checkbox);
        await tester.pumpAndSettle();

        await tester.ensureVisible(publishBtn);
        await tester.tap(publishBtn);
        await tester.pumpAndSettle();

        expect(fakeRepo.lastPublished, isNotNull);
        expect(fakeRepo.lastPublished!.title, 'Review de Murim');
        expect(
          fakeRepo.lastPublished!.videoUrl,
          'https://blossom.primal.net/review.mp4',
        );
        expect(fakeRepo.lastPublished!.kind, NostrKinds.shortVideo);
      },
    );

    testWidgets(
      'ReelsScreen renderiza clipe NIP-71 com obra vinculada, toggle de áudio e fallback seguro',
      (tester) async {
        final coord = AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: authorHex,
          identifier: 'nano-machine',
        );
        final clip = VideoPostEntity(
          id: eventId1,
          kind: NostrKinds.shortVideo,
          authorPubKey: authorHex,
          title: 'Edit épico de Nano Machine',
          description: 'Cena do torneio!',
          videoUrl: 'https://blossom.primal.net/nano.mp4',
          durationSeconds: 30,
          referencedWorkCoordinate: coord,
          tags: const [TagEntity(id: 'murim', name: 'murim')],
          createdAt: DateTime.utc(2026, 12, 22, 18),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoPlayerInlineSupportedProvider.overrideWithValue(false),
              videoRepositoryProvider.overrideWithValue(
                _FakeVideoRepository([clip]),
              ),
              videoFeedInitialTimeoutProvider.overrideWithValue(
                const Duration(milliseconds: 50),
              ),
              profileByPubKeyProvider(authorHex).overrideWith(
                (ref) => const Stream.empty(),
              ),
              postInteractionSummaryProvider(eventId1).overrideWith(
                (ref) => Stream.value(const InteractionSummary(likesCount: 12)),
              ),
              workByCoordinateProvider(coord).overrideWith(
                (ref) => Stream.value(
                  WorkEntity(
                    id: 'nano-machine',
                    coordinate: coord,
                    creatorPubKey: authorHex,
                    title: 'Nano Machine',
                    updatedAt: DateTime.utc(2026, 12, 22),
                  ),
                ),
              ),
            ],
            child: const MaterialApp(home: ReelsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Edit épico de Nano Machine'), findsOneWidget);
        expect(find.text('Obra: Nano Machine'), findsOneWidget);
        expect(find.text('#murim'), findsOneWidget);
        expect(find.text('12'), findsOneWidget);
        expect(find.text('Abrir vídeo'), findsOneWidget);

        // Alternar áudio para Mudo
        expect(find.text('Áudio'), findsOneWidget);
        await tester.tap(find.text('Áudio'));
        await tester.pumpAndSettle();
        expect(find.text('Mudo'), findsOneWidget);
      },
    );

    testWidgets('PostCard exibe VideoPlayerCard para post kind: 1 com video/*', (
      tester,
    ) async {
      final postWithVideo = PostEntity(
        id: eventId2,
        authorPubKey: authorHex,
        content: 'Olha esse trecho animado!',
        createdAt: DateTime.utc(2026, 12, 22, 18),
        tags: const [TagEntity(id: 'anime', name: 'anime')],
        media: const [
          MediaAsset(
            url: 'https://blossom.primal.net/sample.mp4',
            mimeType: 'video/mp4',
          ),
        ],
      );

      expect(postWithVideo.hasVideos, isTrue);
      expect(postWithVideo.hasImages, isFalse);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerInlineSupportedProvider.overrideWithValue(false),
            profileByPubKeyProvider(authorHex).overrideWith(
              (ref) => const Stream.empty(),
            ),
            postInteractionSummaryProvider(eventId2).overrideWith(
              (ref) => Stream.value(const InteractionSummary()),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PostCard(post: postWithVideo),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Olha esse trecho animado!'), findsOneWidget);
      expect(find.byType(VideoPlayerCard), findsOneWidget);
      expect(find.text('Abrir vídeo'), findsOneWidget);
    });
  });
}

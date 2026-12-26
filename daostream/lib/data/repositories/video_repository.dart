import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/video_post.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/local_event_store.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/video_post_mapper.dart';

abstract interface class IVideoRepository {
  Stream<VideoPostEntity> listenToVideos({
    List<String>? authors,
    List<String>? hashtags,
    int limit = 40,
    MuteListEntity? activeMuteList,
  });

  Stream<VideoCommentEntity> listenToVideoComments(
    String videoEventId, {
    int limit = 60,
    MuteListEntity? activeMuteList,
  });

  Future<VideoCommentEntity> publishVideoComment({
    required VideoPostEntity video,
    required String content,
    required NostrSigner signer,
  });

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
  });
}

class VideoRepository implements IVideoRepository {
  final INostrDataSource _nostrDataSource;
  final ILocalEventStore? _localStore;
  final VideoPostMapper _mapper;

  VideoRepository(
    this._nostrDataSource, {
    ILocalEventStore? localStore,
    VideoPostMapper? mapper,
  }) : _localStore = localStore,
       _mapper = mapper ?? VideoPostMapper();

  @override
  Stream<VideoPostEntity> listenToVideos({
    List<String>? authors,
    List<String>? hashtags,
    int limit = 40,
    MuteListEntity? activeMuteList,
  }) async* {
    await _nostrDataSource.initRelays();

    final normalizedAuthors = authors
        ?.map((a) => a.trim().toLowerCase())
        .where(isValidHex64)
        .toSet()
        .toList(growable: false);

    final seenIds = <String>{};
    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.shortVideo, NostrKinds.video],
        authors: normalizedAuthors != null && normalizedAuthors.isNotEmpty
            ? normalizedAuthors
            : null,
        t: hashtags != null && hashtags.isNotEmpty ? hashtags : null,
        limit: limit,
      ),
    ])) {
      _localStore?.upsertEvent(event);
      final video = _mapper.tryFromNostrEvent(event);
      if (video == null || !seenIds.add(video.id)) continue;

      if (activeMuteList != null &&
          (activeMuteList.isPubKeyMuted(video.authorPubKey) ||
              activeMuteList.isEventMuted(video.id) ||
              activeMuteList.matchesContentOrTags(
                '${video.title} ${video.description}',
                video.tags.map((t) => t.name),
              ))) {
        continue;
      }

      yield video;
    }
  }

  @override
  Stream<VideoCommentEntity> listenToVideoComments(
    String videoEventId, {
    int limit = 60,
    MuteListEntity? activeMuteList,
  }) async* {
    final normId = videoEventId.trim().toLowerCase();
    if (!isValidHex64(normId)) return;
    await _nostrDataSource.initRelays();

    final seenIds = <String>{};
    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.comment],
        additionalFilters: <String, dynamic>{
          '#E': [normId],
        },
        limit: limit,
      ),
      NostrFilter(
        kinds: const [NostrKinds.comment],
        e: [normId],
        limit: limit,
      ),
    ])) {
      if (event.kind != NostrKinds.comment) continue;
      final id = event.id?.toLowerCase();
      final createdAt = event.createdAt;
      final body = (event.content ?? '').trim();
      if (id == null ||
          createdAt == null ||
          body.isEmpty ||
          !isValidHex64(id) ||
          !isValidHex64(event.pubkey) ||
          !seenIds.add(id)) {
        continue;
      }

      final author = event.pubkey.toLowerCase();
      if (activeMuteList != null &&
          (activeMuteList.isPubKeyMuted(author) ||
              activeMuteList.isEventMuted(id) ||
              activeMuteList.matchesContentOrTags(body, const []))) {
        continue;
      }

      yield VideoCommentEntity(
        id: id,
        videoEventId: normId,
        authorPubKey: author,
        content: body,
        createdAt: createdAt.toUtc(),
      );
    }
  }

  @override
  Future<VideoCommentEntity> publishVideoComment({
    required VideoPostEntity video,
    required String content,
    required NostrSigner signer,
  }) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Comentário não pode ficar vazio.');
    }
    final kindStr = '${video.kind}';
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.comment,
      content: trimmed,
      tags: <List<String>>[
        ['E', video.id],
        ['K', kindStr],
        ['P', video.authorPubKey],
        ['e', video.id],
        ['k', kindStr],
        ['p', video.authorPubKey],
      ],
      signer: signer,
    );
    _localStore?.upsertEvent(event);

    return VideoCommentEntity(
      id: event.id?.toLowerCase() ?? '',
      videoEventId: video.id,
      authorPubKey: event.pubkey.toLowerCase(),
      content: trimmed,
      createdAt: event.createdAt?.toUtc() ?? DateTime.now().toUtc(),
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
    final safeVideoUrl = NostrUrlValidator.sanitizeHttpsUrl(videoUrl);
    if (safeVideoUrl == null) {
      throw ArgumentError('URL de vídeo deve ser HTTPS válida.');
    }

    final kind = isShortVertical ? NostrKinds.shortVideo : NostrKinds.video;
    final tags = _mapper.buildPublishTags(
      title: title,
      videoUrl: safeVideoUrl,
      mimeType: mimeType,
      sha256: sha256,
      posterUrl: posterUrl,
      durationSeconds: durationSeconds,
      width: width,
      height: height,
      fallbackUrls: fallbackUrls,
      hashtags: hashtags,
      referencedWork: referencedWork,
      spoilerWarning: spoilerWarning,
    );

    final event = await _nostrDataSource.publishEvent(
      kind: kind,
      content: description.trim(),
      tags: tags,
      signer: signer,
    );
    _localStore?.upsertEvent(event);

    return _mapper.tryFromNostrEvent(event) ??
        VideoPostEntity(
          id: event.id?.toLowerCase() ?? '',
          kind: kind,
          authorPubKey: event.pubkey.toLowerCase(),
          title: title.trim(),
          description: description.trim(),
          videoUrl: safeVideoUrl,
          mimeType: mimeType,
          sha256: sha256,
          posterUrl: posterUrl,
          durationSeconds: durationSeconds,
          width: width,
          height: height,
          fallbackUrls: fallbackUrls,
          referencedWorkCoordinate: referencedWork,
          spoilerWarning: spoilerWarning,
          createdAt: event.createdAt?.toUtc() ?? DateTime.now().toUtc(),
        );
  }
}

final videoRepositoryProvider = Provider<IVideoRepository>((ref) {
  return VideoRepository(
    ref.watch(nostrDataSourceProvider),
    localStore: ref.read(localEventStoreProvider),
  );
});

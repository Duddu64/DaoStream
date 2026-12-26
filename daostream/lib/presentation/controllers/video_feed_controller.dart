import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/video_repository.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/video_post.dart';
import 'feed_controller.dart';
import 'interaction_controller.dart';
import 'preferences_controller.dart';

class ReelsAudioMutedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
  void setMuted(bool muted) => state = muted;
}

final reelsAudioMutedProvider =
    NotifierProvider<ReelsAudioMutedNotifier, bool>(
      ReelsAudioMutedNotifier.new,
    );

final videoFeedInitialTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 4),
);

class VideoFeedNotifier extends AsyncNotifier<List<VideoPostEntity>> {
  final Map<String, VideoPostEntity> _videosById = <String, VideoPostEntity>{};
  StreamSubscription<VideoPostEntity>? _sub;
  Timer? _timeout;
  Timer? _emitCoalesceTimer;
  bool _dirty = false;

  @override
  Future<List<VideoPostEntity>> build() {
    ref.onDispose(_cleanup);
    return _startListening();
  }

  Future<List<VideoPostEntity>> _startListening() {
    _cleanup();
    _videosById.clear();

    final repo = ref.watch(videoRepositoryProvider);
    final mutedPubKeys = ref.watch(mutedPubKeysProvider);
    final mutedWords = ref.watch(
      appPreferencesProvider.select((p) => p.mutedWords),
    );
    final deletedIds = ref.watch(deletedEventIdsProvider);
    final initialTimeout = ref.read(videoFeedInitialTimeoutProvider);

    final activeMuteList = (mutedPubKeys.isEmpty && mutedWords.isEmpty)
        ? null
        : MuteListEntity(
            ownerPubKey: '',
            mutedPubKeys: mutedPubKeys,
            mutedWords: mutedWords,
            updatedAt: DateTime.now().toUtc(),
          );

    final completer = Completer<List<VideoPostEntity>>();
    _timeout = Timer(initialTimeout, () {
      if (!completer.isCompleted) completer.complete(_sortedSnapshot());
    });

    void flushPendingEmit() {
      _emitCoalesceTimer?.cancel();
      _emitCoalesceTimer = null;
      if (!_dirty) return;
      _dirty = false;
      state = AsyncData(_sortedSnapshot());
    }

    _sub = repo
        .listenToVideos(activeMuteList: activeMuteList)
        .listen(
          (video) {
            if (mutedPubKeys.contains(video.authorPubKey.toLowerCase())) return;
            if (deletedIds.contains(video.id.toLowerCase())) return;
            if (activeMuteList != null &&
                activeMuteList.matchesContentOrTags(
                  '${video.title} ${video.description}',
                  video.tags.map((t) => t.name),
                )) {
              return;
            }
            _videosById[video.id] = video;
            if (!completer.isCompleted) {
              _timeout?.cancel();
              completer.complete(_sortedSnapshot());
            } else {
              _dirty = true;
              _emitCoalesceTimer ??= Timer(
                const Duration(milliseconds: 150),
                flushPendingEmit,
              );
            }
          },
          onError: (Object error, StackTrace st) {
            _timeout?.cancel();
            if (!completer.isCompleted) {
              completer.completeError(error, st);
            } else if (_videosById.isEmpty) {
              state = AsyncError(error, st);
            }
          },
          onDone: () {
            _timeout?.cancel();
            if (!completer.isCompleted) {
              completer.complete(_sortedSnapshot());
            } else {
              flushPendingEmit();
            }
          },
        );

    return completer.future;
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_startListening);
  }

  void registerPublishedVideo(VideoPostEntity video) {
    _videosById[video.id] = video;
    state = AsyncData(_sortedSnapshot());
  }

  List<VideoPostEntity> _sortedSnapshot() {
    final list = _videosById.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List<VideoPostEntity>.unmodifiable(list);
  }

  void _cleanup() {
    _timeout?.cancel();
    _timeout = null;
    _emitCoalesceTimer?.cancel();
    _emitCoalesceTimer = null;
    _dirty = false;
    _sub?.cancel();
    _sub = null;
  }
}

final videoFeedProvider =
    AsyncNotifierProvider<VideoFeedNotifier, List<VideoPostEntity>>(
      VideoFeedNotifier.new,
    );

/// Comentários ao vivo **NIP-22 (`kind: 1111`)** para um vídeo específico.
final videoCommentsProvider = StreamProvider.autoDispose
    .family<List<VideoCommentEntity>, String>((ref, videoEventId) async* {
      final repo = ref.watch(videoRepositoryProvider);
      final mutedPubKeys = ref.watch(mutedPubKeysProvider);
      final mutedWords = ref.watch(
        appPreferencesProvider.select((p) => p.mutedWords),
      );
      final deletedIds = ref.watch(deletedEventIdsProvider);

      final activeMuteList = (mutedPubKeys.isEmpty && mutedWords.isEmpty)
          ? null
          : MuteListEntity(
              ownerPubKey: '',
              mutedPubKeys: mutedPubKeys,
              mutedWords: mutedWords,
              updatedAt: DateTime.now().toUtc(),
            );

      final byId = <String, VideoCommentEntity>{};
      yield const <VideoCommentEntity>[];

      await for (final comment in repo.listenToVideoComments(
        videoEventId,
        activeMuteList: activeMuteList,
      )) {
        if (deletedIds.contains(comment.id.toLowerCase())) continue;
        byId[comment.id] = comment;
        final sorted = byId.values.toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        yield List<VideoCommentEntity>.unmodifiable(sorted);
      }
    });

/// Clipes / vídeos NIP-71 publicados por um criador específico (`pubKeyHex`).
final userVideosProvider = StreamProvider.autoDispose
    .family<List<VideoPostEntity>, String>((ref, pubKeyHex) async* {
      final normalizedPk = pubKeyHex.trim().toLowerCase();
      final repo = ref.watch(videoRepositoryProvider);
      final deletedIds = ref.watch(deletedEventIdsProvider);

      final byId = <String, VideoPostEntity>{};
      yield const <VideoPostEntity>[];

      await for (final video in repo.listenToVideos(
        authors: [normalizedPk],
        limit: 40,
      )) {
        if (video.authorPubKey.toLowerCase() != normalizedPk) continue;
        if (deletedIds.contains(video.id.toLowerCase())) continue;
        byId[video.id] = video;
        final sorted = byId.values.toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        yield List<VideoPostEntity>.unmodifiable(sorted);
      }
    });

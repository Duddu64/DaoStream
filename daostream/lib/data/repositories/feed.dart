import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/post.dart';
import '../../domain/repositories/feed_repository.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/local_event_store.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/post_mapper.dart';

class FeedRepository implements IFeedRepository {
  final INostrDataSource _nostrDataSource;
  final ILocalEventStore? _localStore;
  final PostMapper _postMapper;

  FeedRepository(
    this._nostrDataSource, {
    ILocalEventStore? localStore,
    PostMapper? postMapper,
  }) : _localStore = localStore,
       _postMapper = postMapper ?? PostMapper();

  /// Garante que os relays foram inicializados antes de iniciar a subscription,
  /// reconcilia com [ILocalEventStore] e aplica filtro local de [MuteListEntity].
  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) async* {
    try {
      await _nostrDataSource.initRelays();
    } catch (e, st) {
      yield* Stream<PostEntity>.error(e, st);
      return;
    }

    final seenIds = <String>{};
    await for (final event in _nostrDataSource.subscribeManhuaContent(
      hashtags: hashtags,
      limit: limit,
      until: until,
    )) {
      _localStore?.upsertEvent(event);

      final post = _postMapper.tryFromNostrEvent(event);
      if (post == null) continue;
      if (!seenIds.add(post.id)) continue;

      if (activeMuteList != null) {
        if (activeMuteList.isPubKeyMuted(post.authorPubKey) ||
            activeMuteList.isEventMuted(post.id) ||
            activeMuteList.matchesContentOrTags(
              post.content,
              post.tags.map((t) => t.name),
            )) {
          continue;
        }
      }

      yield post;
    }
  }

  @override
  Stream<PostEntity> listenToFollowingFeed({
    required List<String> authors,
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) async* {
    final normalizedAuthors = authors
        .map((a) => a.trim().toLowerCase())
        .where(isValidHex64)
        .toSet()
        .toList(growable: false);
    if (normalizedAuthors.isEmpty) return;

    try {
      await _nostrDataSource.initRelays();
    } catch (e, st) {
      yield* Stream<PostEntity>.error(e, st);
      return;
    }

    final seenIds = <String>{};
    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.shortTextNote],
        authors: normalizedAuthors,
        limit: limit,
        until: until,
      ),
    ])) {
      _localStore?.upsertEvent(event);
      final post = _postMapper.tryFromNostrEvent(event);
      if (post == null || !seenIds.add(post.id)) continue;

      if (activeMuteList != null &&
          (activeMuteList.isPubKeyMuted(post.authorPubKey) ||
              activeMuteList.isEventMuted(post.id) ||
              activeMuteList.matchesContentOrTags(
                post.content,
                post.tags.map((t) => t.name),
              ))) {
        continue;
      }

      yield post;
    }
  }

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) {
    return _nostrDataSource.publishPost(
      content: content,
      signer: signer,
      hashtags: hashtags,
      referencedWork: referencedWork,
      spoilerWarning: spoilerWarning,
    );
  }
}

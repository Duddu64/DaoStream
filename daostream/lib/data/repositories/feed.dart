import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/imeta_parser.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/work.dart';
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
  Stream<PostEntity> listenToThreadReplies(
    String rootEventId, {
    int limit = 100,
    MuteListEntity? activeMuteList,
  }) async* {
    final normalizedRoot = rootEventId.trim().toLowerCase();
    if (!isValidHex64(normalizedRoot)) return;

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
        e: [normalizedRoot],
        limit: limit,
      ),
    ])) {
      _localStore?.upsertEvent(event);
      final post = _postMapper.tryFromNostrEvent(event);
      if (post == null || post.id == normalizedRoot || !seenIds.add(post.id)) {
        continue;
      }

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
    List<MediaAsset> media = const [],
    List<String> mentionedPubKeys = const [],
    String? quotedEventId,
    String? quotedAuthorPubKey,
    List<String> pollOptions = const [],
    DateTime? pollEndsAt,
  }) async {
    final normalizedQuoteId = quotedEventId?.trim().toLowerCase();
    final hasQuote =
        normalizedQuoteId != null && isValidHex64(normalizedQuoteId);
    final cleanPollOptions = pollOptions
        .map((o) => o.trim())
        .where((o) => o.isNotEmpty)
        .take(4)
        .toList(growable: false);
    final hasPoll = cleanPollOptions.length >= 2;

    if (media.isEmpty && mentionedPubKeys.isEmpty && !hasQuote && !hasPoll) {
      return _nostrDataSource.publishPost(
        content: content,
        signer: signer,
        hashtags: hashtags,
        referencedWork: referencedWork,
        spoilerWarning: spoilerWarning,
      );
    }

    final trimmed = content.trim();
    if (trimmed.isEmpty && media.isEmpty && !hasQuote) {
      throw ArgumentError.value(content, 'content', 'Post não pode ser vazio.');
    }

    // Anexa URLs das mídias e referência NIP-27 da citação para interoperabilidade.
    final contentBuffer = StringBuffer(trimmed);
    for (final asset in media) {
      if (asset.url.isNotEmpty && !trimmed.contains(asset.url)) {
        if (contentBuffer.isNotEmpty) contentBuffer.write('\n');
        contentBuffer.write(asset.url);
      }
    }
    if (hasQuote) {
      final nostrNote = DaoStreamDeepLink.buildPostNostrUri(normalizedQuoteId);
      if (!trimmed.contains(nostrNote)) {
        if (contentBuffer.isNotEmpty) contentBuffer.write('\n\n');
        contentBuffer.write(nostrNote);
      }
    }

    final tags = <List<String>>[];
    final seenTags = <String>{};
    for (final rawTag in hashtags) {
      final norm = rawTag.trim().toLowerCase().replaceFirst('#', '');
      if (norm.isNotEmpty && seenTags.add(norm)) {
        tags.add(['t', norm]);
      }
    }

    final seenMentions = <String>{};
    for (final pk in mentionedPubKeys) {
      final norm = pk.trim().toLowerCase();
      if (isValidHex64(norm) && seenMentions.add(norm)) {
        tags.add(['p', norm]);
      }
    }

    if (hasQuote) {
      final qAuthor = quotedAuthorPubKey?.trim().toLowerCase();
      tags.add(<String>[
        'q',
        normalizedQuoteId,
        '',
        if (qAuthor != null && isValidHex64(qAuthor)) qAuthor,
      ]);
      if (qAuthor != null &&
          isValidHex64(qAuthor) &&
          seenMentions.add(qAuthor)) {
        tags.add(['p', qAuthor]);
      }
    }

    if (hasPoll) {
      for (var i = 0; i < cleanPollOptions.length; i++) {
        tags.add(['option', 'opt$i', cleanPollOptions[i]]);
      }
      tags.add(['polltype', 'singlechoice']);
      if (pollEndsAt != null) {
        final unixSec = pollEndsAt.toUtc().millisecondsSinceEpoch ~/ 1000;
        tags.add(['endsAt', '$unixSec']);
      }
    }

    if (referencedWork != null) {
      tags.add(['a', referencedWork.toTagValue()]);
    }
    if (spoilerWarning != null && spoilerWarning.trim().isNotEmpty) {
      tags.add(['content-warning', spoilerWarning.trim()]);
    }
    for (final asset in media) {
      tags.add(ImetaParser.toTag(asset));
    }

    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.shortTextNote,
      content: contentBuffer.toString(),
      tags: tags,
      signer: signer,
    );
    _localStore?.upsertEvent(event);
  }

  @override
  Future<PostEntity> publishReply({
    required PostEntity parentPost,
    required String content,
    required NostrSigner signer,
    String? spoilerWarning,
  }) async {
    final trimmedContent = content.trim();
    if (trimmedContent.isEmpty) {
      throw ArgumentError.value(
        content,
        'content',
        'Resposta não pode ser vazia.',
      );
    }

    final rootId = parentPost.rootEventId ?? parentPost.id;
    final isReplyingToRoot = parentPost.rootEventId == null;

    // NIP-10: marcadores explícitos `root` e `reply`.
    final tags = <List<String>>[
      ['e', rootId.toLowerCase(), '', 'root'],
      if (!isReplyingToRoot) ['e', parentPost.id.toLowerCase(), '', 'reply'],
      ['p', parentPost.authorPubKey.toLowerCase()],
      if (parentPost.referencedWorkCoordinate != null)
        ['a', parentPost.referencedWorkCoordinate!.toTagValue()],
      if (spoilerWarning != null && spoilerWarning.trim().isNotEmpty)
        ['content-warning', spoilerWarning.trim()],
    ];

    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.shortTextNote,
      content: trimmedContent,
      tags: tags,
      signer: signer,
    );
    _localStore?.upsertEvent(event);

    return _postMapper.tryFromNostrEvent(event) ??
        PostEntity(
          id: event.id?.toLowerCase() ?? '',
          authorPubKey: event.pubkey.toLowerCase(),
          content: trimmedContent,
          createdAt: event.createdAt?.toUtc() ?? DateTime.now().toUtc(),
          rootEventId: rootId.toLowerCase(),
          replyToEventId: isReplyingToRoot ? null : parentPost.id.toLowerCase(),
          referencedWorkCoordinate: parentPost.referencedWorkCoordinate,
          spoilerWarning: spoilerWarning?.trim(),
          tags: const [],
        );
  }
}

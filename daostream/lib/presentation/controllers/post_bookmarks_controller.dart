import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/datasources/cache_persistence.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/tag.dart';
import '../../domain/entities/work.dart';
import 'auth_controller.dart';

/// Estado de Posts salvos (**NIP-51 `kind: 10003` — Public Bookmarks**),
/// com cache offline-first em disco e sincronização assinada nos relays NOSTR.
class PostBookmarksState {
  final Map<String, PostEntity> postsById;
  final bool isHydrated;

  const PostBookmarksState({
    this.postsById = const <String, PostEntity>{},
    this.isHydrated = false,
  });

  bool isBookmarked(String eventId) =>
      postsById.containsKey(eventId.trim().toLowerCase());

  List<PostEntity> get sortedPosts {
    final list = postsById.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return List<PostEntity>.unmodifiable(list);
  }

  int get count => postsById.length;

  PostBookmarksState copyWith({
    Map<String, PostEntity>? postsById,
    bool? isHydrated,
  }) => PostBookmarksState(
    postsById: postsById ?? this.postsById,
    isHydrated: isHydrated ?? this.isHydrated,
  );
}

final postBookmarksPersistenceProvider = Provider<ICachePersistence>(
  (ref) => createDefaultCachePersistence(
    fileName: 'daostream_post_bookmarks_v1.json',
  ),
);

class PostBookmarksController extends Notifier<PostBookmarksState> {
  @override
  PostBookmarksState build() => const PostBookmarksState();

  Future<void> hydrate() async {
    if (state.isHydrated) return;
    try {
      final raw = await ref.read(postBookmarksPersistenceProvider).readSnapshot();
      if (raw == null || raw.trim().isEmpty) {
        state = state.copyWith(isHydrated: true);
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        state = state.copyWith(isHydrated: true);
        return;
      }
      final items = decoded['posts'];
      final loaded = <String, PostEntity>{};
      if (items is List) {
        for (final rawItem in items) {
          if (rawItem is! Map<String, dynamic>) continue;
          final post = _postFromJson(rawItem);
          if (post != null) loaded[post.id] = post;
        }
      }
      state = PostBookmarksState(
        postsById: Map<String, PostEntity>.unmodifiable(loaded),
        isHydrated: true,
      );
    } catch (_) {
      state = state.copyWith(isHydrated: true);
    }
  }

  /// Alterna bookmark localmente e publica a lista atualizada (`kind: 10003`)
  /// nos relays NOSTR se o usuário estiver autenticado.
  Future<bool> toggleBookmark(PostEntity post) async {
    final id = post.id.trim().toLowerCase();
    final next = Map<String, PostEntity>.of(state.postsById);
    final added = !next.containsKey(id);
    if (added) {
      next[id] = post;
    } else {
      next.remove(id);
    }

    state = state.copyWith(
      postsById: Map<String, PostEntity>.unmodifiable(next),
      isHydrated: true,
    );
    await _persist(next);
    unawaited(_publishBookmarkListToRelays(next.keys.toList(growable: false)));
    return added;
  }

  Future<void> _persist(Map<String, PostEntity> postsById) async {
    try {
      final payload = <String, dynamic>{
        'v': 1,
        'posts': postsById.values.map(_postToJson).toList(growable: false),
      };
      await ref
          .read(postBookmarksPersistenceProvider)
          .writeSnapshot(jsonEncode(payload));
    } catch (_) {
      // Falha silenciosa em ambientes sem disco.
    }
  }

  Future<void> _publishBookmarkListToRelays(List<String> eventIds) async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated || session.signer == null) {
      return;
    }
    try {
      final tags = <List<String>>[
        for (final id in eventIds)
          if (isValidHex64(id)) ['e', id],
      ];
      await ref.read(nostrDataSourceProvider).publishEvent(
        kind: NostrKinds.bookmarkList,
        content: '',
        tags: tags,
        signer: session.signer!,
      );
    } catch (e) {
      ref.read(appLoggerProvider).warning(
        'PostBookmarks',
        'Falha ao sincronizar bookmarks NIP-51 (kind: 10003)',
        error: e,
      );
    }
  }

  static Map<String, dynamic> _postToJson(PostEntity p) => <String, dynamic>{
    'id': p.id,
    'authorPubKey': p.authorPubKey,
    'content': p.content,
    'createdAt': p.createdAt.toUtc().toIso8601String(),
    'spoilerWarning': ?p.spoilerWarning,
    if (p.referencedWorkCoordinate != null)
      'referencedWork': p.referencedWorkCoordinate!.toTagValue(),
    'tags': p.tags.map((t) => t.name).toList(growable: false),
    'media': p.media
        .map(
          (m) => <String, dynamic>{
            'url': m.url,
            'mimeType': ?m.mimeType,
            'sha256': ?m.sha256,
          },
        )
        .toList(growable: false),
  };

  static PostEntity? _postFromJson(Map<String, dynamic> m) {
    final id = (m['id'] as String?)?.trim().toLowerCase() ?? '';
    final author = (m['authorPubKey'] as String?)?.trim().toLowerCase() ?? '';
    final content = m['content'] as String?;
    final createdRaw = m['createdAt'] as String?;
    final createdAt = createdRaw != null ? DateTime.tryParse(createdRaw) : null;
    if (!isValidHex64(id) ||
        !isValidHex64(author) ||
        content == null ||
        createdAt == null) {
      return null;
    }
    final rawTags = m['tags'] is List ? m['tags'] as List : const [];
    final tags = rawTags
        .whereType<String>()
        .map((t) => TagEntity(id: t.toLowerCase(), name: t.toLowerCase()))
        .toList(growable: false);
    final rawMedia = m['media'] is List ? m['media'] as List : const [];
    final media = <MediaAsset>[];
    for (final item in rawMedia) {
      if (item is Map<String, dynamic>) {
        final safeUrl = NostrUrlValidator.sanitizeHttpsUrl(
          item['url'] as String?,
        );
        if (safeUrl != null) {
          media.add(
            MediaAsset(
              url: safeUrl,
              mimeType: item['mimeType'] as String?,
              sha256: item['sha256'] as String?,
            ),
          );
        }
      }
    }
    final refWorkRaw = m['referencedWork'] as String?;
    return PostEntity(
      id: id,
      authorPubKey: author,
      content: content,
      createdAt: createdAt.toUtc(),
      referencedWorkCoordinate: refWorkRaw != null
          ? AddressableCoordinate.tryParse(refWorkRaw)
          : null,
      spoilerWarning: m['spoilerWarning'] as String?,
      tags: List.unmodifiable(tags),
      media: List.unmodifiable(media),
    );
  }
}

final postBookmarksProvider =
    NotifierProvider<PostBookmarksController, PostBookmarksState>(
      PostBookmarksController.new,
    );

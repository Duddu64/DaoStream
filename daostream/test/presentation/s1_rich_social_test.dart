import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/mappers/post_mapper.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/tag.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/post_bookmarks_controller.dart';
import 'package:daostream/presentation/widgets/post_card.dart';
import 'package:dart_nostr/dart_nostr.dart';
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
  Future<void> writeSnapshot(String jsonPayload) async => _raw = jsonPayload;
}

void main() {
  test(
    'PostMapper parses imeta photos, inline HTTPS images, mentions and #hashtags',
    () {
      final event = NostrEvent(
        id: '1' * 64,
        kind: NostrKinds.shortTextNote,
        pubkey: 'a' * 64,
        createdAt: DateTime.utc(2026, 12, 22, 15),
        content:
            'Arte nova de #SoloLeveling!\nhttps://blossom.primal.net/img1.webp\nhttps://cdn.satellite.earth/img2.jpg',
        sig: '0' * 128,
        tags: [
          ['t', 'manhwa'],
          ['p', 'b' * 64],
          [
            'imeta',
            'url https://blossom.primal.net/img1.webp',
            'm image/webp',
            'x ${'f' * 64}',
          ],
        ],
      );

      final post = PostMapper().tryFromNostrEvent(event);
      expect(post, isNotNull);
      expect(post!.hasImages, isTrue);
      // Deduplica img1 (já veio no imeta) + adiciona img2 inline
      expect(post.imageMedia, hasLength(2));
      expect(post.imageMedia[0].url, 'https://blossom.primal.net/img1.webp');
      expect(post.imageMedia[1].url, 'https://cdn.satellite.earth/img2.jpg');
      expect(post.mentionedPubKeys, ['b' * 64]);
      expect(
        post.tags.map((t) => t.name),
        containsAll(const ['manhwa', 'sololeveling']),
      );
      expect(post.displayContent, 'Arte nova de #SoloLeveling!');
    },
  );

  test(
    'PostBookmarksController persists and toggles NIP-51 bookmarks offline-first',
    () async {
      final persistence = _MemPersistence();
      final post = PostEntity(
        id: '2' * 64,
        authorPubKey: 'a' * 64,
        content: 'Teoria sobre o final de One Piece',
        createdAt: DateTime.utc(2026, 12, 22, 16),
        tags: const [TagEntity(id: 'manga', name: 'manga')],
        media: const [
          MediaAsset(
            url: 'https://blossom.primal.net/p1.jpg',
            mimeType: 'image/jpeg',
          ),
        ],
      );

      final container1 = ProviderContainer(
        overrides: [
          postBookmarksPersistenceProvider.overrideWithValue(persistence),
        ],
      );
      addTearDown(container1.dispose);

      expect(
        await container1
            .read(postBookmarksProvider.notifier)
            .toggleBookmark(post),
        isTrue,
      );
      expect(container1.read(postBookmarksProvider).isBookmarked(post.id), isTrue);

      // Recria container (simula reinício do app) e hidrata do disco
      final container2 = ProviderContainer(
        overrides: [
          postBookmarksPersistenceProvider.overrideWithValue(persistence),
        ],
      );
      addTearDown(container2.dispose);
      await container2.read(postBookmarksProvider.notifier).hydrate();

      final hydrated = container2.read(postBookmarksProvider);
      expect(hydrated.isBookmarked(post.id), isTrue);
      expect(hydrated.sortedPosts, hasLength(1));
      expect(hydrated.sortedPosts.first.imageMedia, hasLength(1));

      // Toggle novamente remove o bookmark
      expect(
        await container2
            .read(postBookmarksProvider.notifier)
            .toggleBookmark(post),
        isFalse,
      );
      expect(
        container2.read(postBookmarksProvider).isBookmarked(post.id),
        isFalse,
      );
    },
  );

  testWidgets(
    'PostCard renders photo carousel counter, clickable #hashtag filter and bookmark toggle',
    (tester) async {
      final persistence = _MemPersistence();
      final post = PostEntity(
        id: '3' * 64,
        authorPubKey: 'c' * 64,
        content: 'Duas capas incríveis!',
        createdAt: DateTime.utc(2026, 12, 22, 16),
        tags: const [TagEntity(id: 'murim', name: 'murim')],
        media: const [
          MediaAsset(
            url: 'https://blossom.primal.net/a.jpg',
            mimeType: 'image/jpeg',
          ),
          MediaAsset(
            url: 'https://blossom.primal.net/b.jpg',
            mimeType: 'image/jpeg',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            postBookmarksPersistenceProvider.overrideWithValue(persistence),
          ],
          child: MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: PostCard(post: post))),
          ),
        ),
      );
      await tester.pump();

      // Mostra contador do carrossel 1/2
      expect(find.text('1/2'), findsOneWidget);

      // Tocar em #murim ativa filtro global de hashtag
      await tester.ensureVisible(find.text('#murim'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('#murim'));
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(PostCard)),
      );
      expect(container.read(activeHashtagFilterProvider), 'murim');

      // Tocar em Salvar post alterna bookmark NIP-51
      await tester.ensureVisible(find.byTooltip('Salvar post (NIP-51)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Salvar post (NIP-51)'));
      await tester.pumpAndSettle();
      expect(container.read(postBookmarksProvider).isBookmarked(post.id), isTrue);
    },
  );
}

import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/repositories/profile_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/profile_controller.dart';
import 'package:daostream/presentation/screens/app_shell.dart';
import 'package:daostream/presentation/screens/catalog_screen.dart';
import 'package:daostream/presentation/screens/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SpyProfileRepository implements IProfileRepository {
  final List<List<String>> requestedBatches = <List<String>>[];

  @override
  UserProfileEntity? getCachedProfile(String pubkey) => null;

  @override
  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys) async* {
    requestedBatches.add(List<String>.from(pubkeys));
    for (final pk in pubkeys) {
      yield UserProfileEntity(
        pubKey: pk,
        name: 'user_${pk.substring(0, 6)}',
        updatedAt: DateTime.utc(2026, 12, 26),
      );
    }
  }

  @override
  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile) async =>
      profile;
}

class _BurstFeedRepository implements IFeedRepository {
  final StreamController<PostEntity> controller =
      StreamController<PostEntity>.broadcast();

  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => controller.stream;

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
  test(
    'ProfileBatchCoordinator merges N concurrent requests into 1 single REQ and respects TTL cache',
    () async {
      final spyRepo = _SpyProfileRepository();
      final coordinator = ProfileBatchCoordinator(
        spyRepo,
        batchWindow: const Duration(milliseconds: 25),
        fetchTimeout: const Duration(milliseconds: 200),
      );
      addTearDown(coordinator.dispose);

      final received = <String>[];
      final sub = coordinator.updates.listen((p) => received.add(p.pubKey));
      addTearDown(sub.cancel);

      final keys = [
        '1' * 64,
        '2' * 64,
        '3' * 64,
        '4' * 64,
        '5' * 64,
      ];
      for (final pk in keys) {
        coordinator.requestProfile(pk);
      }

      await Future<void>.delayed(const Duration(milliseconds: 90));

      expect(spyRepo.requestedBatches, hasLength(1));
      expect(spyRepo.requestedBatches.first.toSet(), keys.toSet());
      expect(received.toSet(), keys.toSet());

      // Re-solicitar dentro do TTL de 10 min não deve disparar nenhum novo REQ
      for (final pk in keys) {
        coordinator.requestProfile(pk);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(spyRepo.requestedBatches, hasLength(1));
    },
  );

  test(
    'ManhuaFeedNotifier coalesces burst of 25 posts into minimal state emissions',
    () async {
      final repo = _BurstFeedRepository();
      addTearDown(repo.controller.close);

      final container = ProviderContainer(
        overrides: [
          feedRepositoryProvider.overrideWithValue(repo),
          feedInitialTimeoutProvider.overrideWithValue(
            const Duration(milliseconds: 200),
          ),
          feedCoalesceWindowProvider.overrideWithValue(
            const Duration(milliseconds: 60),
          ),
        ],
      );
      addTearDown(container.dispose);

      var emissions = 0;
      container.listen<AsyncValue<List<PostEntity>>>(
        manhuaFeedProvider,
        (_, next) {
          if (next.hasValue) emissions++;
        },
        fireImmediately: false,
      );

      final future = container.read(manhuaFeedProvider.future);
      for (var i = 0; i < 25; i++) {
        repo.controller.add(
          PostEntity(
            id: i.toRadixString(16).padLeft(64, 'a'),
            authorPubKey: '1' * 64,
            content: 'Post $i',
            createdAt: DateTime.utc(2026, 12, 26, 12, 0, i),
            tags: const [],
          ),
        );
      }

      await future;
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final finalList = container.read(manhuaFeedProvider).value!;
      expect(finalList, hasLength(25));
      // Em vez de 25 rebuilds, o coalescing agrupa a rajada em <= 4 emissões!
      expect(emissions, lessThanOrEqualTo(4));
    },
  );

  test(
    'SqliteFtsLocalEventStore.reindexCatalogEventsChunked skips already-indexed works on subsequent boots',
    () async {
      final store = SqliteFtsLocalEventStore.inMemory();
      addTearDown(store.dispose);

      final workEvent = NostrEvent(
        id: 'a' * 64,
        kind: NostrKinds.daoStreamWork,
        pubkey: '1' * 64,
        content: 'Sinopse teste',
        sig: 'b' * 128,
        createdAt: DateTime.utc(2026, 12, 26),
        tags: const [
          ['d', 'obra-teste'],
          ['schema', 'daostream.work.v1'],
          ['title', 'Obra Teste'],
          ['work-type', 'manhwa'],
          ['reading-dir', 'vertical'],
          ['status', 'ongoing'],
          ['image', 'https://blossom.primal.net/cover.jpg'],
        ],
      );

      expect(store.upsertEvent(workEvent), isTrue);
      // Fast-path em memória rejeita duplicata sem tocar no disco
      expect(store.upsertEvent(workEvent), isFalse);

      // Como a obra já foi indexada no upsert, reindexCatalogEventsChunked retorna 0 (custo zero no boot!)
      final reindexed = await store.reindexCatalogEventsChunked();
      expect(reindexed, 0);
    },
  );

  testWidgets(
    'AppShell mounts secondary tabs lazily (CatalogScreen & ProfileScreen not built at boot)',
    (tester) async {
      final repo = _BurstFeedRepository();
      addTearDown(repo.controller.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedRepositoryProvider.overrideWithValue(repo),
            feedInitialTimeoutProvider.overrideWithValue(
              const Duration(milliseconds: 20),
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
      await tester.pump(const Duration(milliseconds: 50));

      // No boot, apenas Feed está montado; Explorar e Perfil ainda não foram construídos!
      expect(find.byType(CatalogScreen), findsNothing);
      expect(find.byType(ProfileScreen), findsNothing);
    },
  );
}

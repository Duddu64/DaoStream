import 'dart:convert';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/datasources/nostr_data_source.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/data/services/local_notification_service.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/genre.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/chapter_updates_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/notifications_screen.dart';
import 'package:daostream/presentation/utils/reading_stats.dart';
import 'package:daostream/presentation/widgets/reading_stats_card.dart';
import 'package:daostream/presentation/widgets/user_search_sheet.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _authorPk =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _otherPk =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class _InMemoryPersistence implements ICachePersistence {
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

class _FakeNotificationService implements ILocalNotificationService {
  final List<({int id, String title, String body, String? workCoordinate})>
  sent = [];

  @override
  bool get isSupported => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<bool> showChapterUpdateNotification({
    required int id,
    required String title,
    required String body,
    String? workCoordinate,
  }) async {
    sent.add((
      id: id,
      title: title,
      body: body,
      workCoordinate: workCoordinate,
    ));
    return true;
  }
}

class _OfflineNostrDataSource implements INostrDataSource {
  @override
  Future<void> initRelays({List<String>? relaysUrl}) async {}

  @override
  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters) =>
      const Stream<NostrEvent>.empty();

  @override
  Stream<NostrEvent> subscribeManhuaContent({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
  }) => const Stream<NostrEvent>.empty();

  @override
  Future<NostrEvent> publishEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    required NostrSigner signer,
    DateTime? createdAt,
  }) => throw UnimplementedError();

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {}

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) async {}
}

class _StubLibraryController extends LibraryController {
  final LibraryState _initial;

  _StubLibraryController(this._initial);

  @override
  LibraryState build() => _initial;
}

class _SignedOutAuthController extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

WorkEntity _buildWork(
  String id,
  String title, {
  List<GenreEntity> genres = const [],
}) {
  return WorkEntity(
    id: id,
    coordinate: AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: _authorPk,
      identifier: id,
    ),
    creatorPubKey: _authorPk,
    title: title,
    workType: WorkType.manhwa,
    genres: genres,
    updatedAt: DateTime.utc(2026, 12, 15),
  );
}

ChapterEntity _buildChapter(WorkEntity work, int number, {DateTime? publishedAt}) {
  return ChapterEntity(
    id: '${work.id}-c$number',
    coordinate: AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: _authorPk,
      identifier: '${work.id}:c$number:pt-BR',
    ),
    workCoordinate: work.coordinate,
    publisherPubKey: _authorPk,
    chapterNumber: number.toDouble(),
    chapterNumberRaw: '$number',
    title: 'Capítulo $number',
    language: 'pt-BR',
    sourceType: ChapterSourceType.creatorOriginal,
    pages: const [MediaAsset(url: 'https://blossom.daostream.app/p1.webp')],
    publishedAt: publishedAt ?? DateTime.utc(2026, 12, number),
  );
}

NostrEvent _makeChapterEvent(WorkEntity work, int number) {
  final idHex = number.toString().padLeft(64, '1');
  return NostrEvent(
    id: idHex,
    kind: NostrKinds.daoStreamChapter,
    pubkey: _authorPk,
    createdAt: DateTime.utc(2026, 12, number),
    content: '',
    sig: '0' * 128,
    tags: [
      ['d', '${work.id}:c$number:pt-BR'],
      ['schema', DaoStreamSchemas.chapterV1],
      ['a', work.coordinate.toTagValue()],
      ['chapter', '$number'],
      ['title', 'Capítulo $number'],
      ['lang', 'pt-BR'],
      ['source', 'creator_original'],
      ['imeta', 'url https://blossom.daostream.app/p1.webp'],
    ],
  );
}

NostrEvent _makeProfileEvent(
  String pubkey, {
  required String name,
  String? nip05,
  String? about,
}) {
  return NostrEvent(
    id: '${pubkey.substring(0, 62)}99',
    kind: NostrKinds.metadata,
    pubkey: pubkey,
    createdAt: DateTime.utc(2026, 12, 15),
    content: jsonEncode(<String, dynamic>{
      'display_name': name,
      'name': name.toLowerCase().replaceAll(' ', '_'),
      'nip05': ?nip05,
      'about': ?about,
    }),
    sig: '0' * 128,
    tags: const [],
  );
}

void main() {
  test(
    'computeChapterUpdateAlerts detects unread newer chapters and ignores read ones',
    () {
      final work = _buildWork('solo-test', 'Solo Dao');
      final ch1 = _buildChapter(work, 1);
      final ch2 = _buildChapter(work, 2);
      final ch3 = _buildChapter(work, 3);

      final library = LibraryState(
        worksByCategory: {
          ReadingListCategory.reading: [work],
        },
        progressByWorkKey: {
          work.coordinate.toTagValue(): ReadingProgressEntity(
            workCoordinate: work.coordinate,
            lastChapterNumber: '1',
            readChapters: const {'1'},
            updatedAt: DateTime.utc(2026, 12, 1),
          ),
        },
      );

      final alerts = computeChapterUpdateAlerts(
        library: library,
        chaptersForWork: (_) => [ch1, ch2, ch3],
      );

      expect(alerts, hasLength(1));
      expect(alerts.first.latestChapter.chapterNumberRaw, '3');
      expect(alerts.first.unreadChaptersCount, 2);
      expect(alerts.first.isSeen, isFalse);

      // Marcando o capítulo mais recente como visto
      final seenAlerts = computeChapterUpdateAlerts(
        library: library,
        chaptersForWork: (_) => [ch1, ch2, ch3],
        seenChapterCoordKeys: {ch3.coordinate.toTagValue()},
      );
      expect(seenAlerts.first.isSeen, isTrue);
    },
  );

  test(
    'ChapterUpdatesController triggers local notification once per new chapter and respects preference',
    () async {
      final store = SqliteFtsLocalEventStore.inMemory();
      final notifService = _FakeNotificationService();
      final prefsPersistence = _InMemoryPersistence();
      final work = _buildWork('murim-dao', 'Murim Dao');
      store.upsertEvent(_makeChapterEvent(work, 5));

      final container = ProviderContainer(
        overrides: [
          persistentLocalEventStoreProvider.overrideWithValue(store),
          localEventStoreProvider.overrideWithValue(store),
          nostrDataSourceProvider.overrideWithValue(_OfflineNostrDataSource()),
          localNotificationServiceProvider.overrideWithValue(notifService),
          appPreferencesPersistenceProvider.overrideWithValue(prefsPersistence),
          libraryControllerProvider.overrideWith(
            () => _StubLibraryController(
              LibraryState(
                worksByCategory: {
                  ReadingListCategory.reading: [work],
                },
              ),
            ),
          ),
        ],
      );
      addTearDown(() {
        container.dispose();
        store.dispose();
      });

      final count1 = await container
          .read(chapterUpdatesControllerProvider.notifier)
          .checkForNewChapters(notify: true);
      expect(count1, 1);
      expect(notifService.sent, hasLength(1));
      expect(notifService.sent.first.title, contains('Murim Dao'));
      expect(notifService.sent.first.title, contains('Cap. 5'));

      // Segunda checagem não duplica notificação para o mesmo capítulo
      final count2 = await container
          .read(chapterUpdatesControllerProvider.notifier)
          .checkForNewChapters(notify: true);
      expect(count2, 0);
      expect(notifService.sent, hasLength(1));
    },
  );

  test(
    'ReadingStats aggregates metrics and buildShareableReadingListText formats NIP-51 list',
    () {
      final w1 = _buildWork(
        'w1',
        'Cultivation King',
        genres: const [
          GenreEntity(id: 'action', name: 'Ação'),
          GenreEntity(id: 'fantasy', name: 'Fantasia'),
        ],
      );
      final w2 = _buildWork(
        'w2',
        'Blade Spirit',
        genres: const [GenreEntity(id: 'action', name: 'Ação')],
      );

      final library = LibraryState(
        worksByCategory: {
          ReadingListCategory.reading: [w1],
          ReadingListCategory.completed: [w2],
          ReadingListCategory.favorites: [w1, w2],
        },
        progressByWorkKey: {
          w1.coordinate.toTagValue(): ReadingProgressEntity(
            workCoordinate: w1.coordinate,
            readChapters: const {'1', '2', '3'},
            updatedAt: DateTime.utc(2026, 12, 10),
          ),
          w2.coordinate.toTagValue(): ReadingProgressEntity(
            workCoordinate: w2.coordinate,
            readChapters: const {'1', '2'},
            updatedAt: DateTime.utc(2026, 12, 11),
          ),
        },
      );

      final stats = ReadingStats.fromLibrary(library);
      expect(stats.totalUniqueWorks, 2);
      expect(stats.readingCount, 1);
      expect(stats.completedCount, 1);
      expect(stats.favoritesCount, 2);
      expect(stats.totalChaptersRead, 5);
      expect(stats.topGenres.first.name, 'Ação');
      expect(stats.topGenres.first.count, 2);

      final shareText = buildShareableReadingListText(
        category: ReadingListCategory.favorites,
        works: [w1, w2],
        ownerPubKeyHex: _authorPk,
      );
      expect(shareText, contains('Cultivation King'));
      expect(shareText, contains('Blade Spirit'));
      expect(shareText, contains('30003:$_authorPk:daostream:favorites'));
    },
  );

  testWidgets(
    'SqliteFtsLocalEventStore.searchProfiles + UserSearchSheet finds users by name, NIP-05 and npub',
    (tester) async {
      final store = SqliteFtsLocalEventStore.inMemory();
      store.upsertEvent(
        _makeProfileEvent(
          _authorPk,
          name: 'Kael Cultivador',
          nip05: 'kael@daostream.app',
        ),
      );
      store.upsertEvent(
        _makeProfileEvent(
          _otherPk,
          name: 'Mina Leitora',
          nip05: 'mina@nostr.br',
        ),
      );
      addTearDown(store.dispose);

      expect(store.searchProfiles('kael'), hasLength(1));
      expect(store.searchProfiles('nostr.br'), hasLength(1));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            persistentLocalEventStoreProvider.overrideWithValue(store),
            localEventStoreProvider.overrideWithValue(store),
            nostrDataSourceProvider.overrideWithValue(
              _OfflineNostrDataSource(),
            ),
            authControllerProvider.overrideWith(_SignedOutAuthController.new),
          ],
          child: const MaterialApp(home: Scaffold(body: UserSearchSheet())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kael Cultivador'), findsOneWidget);
      expect(find.text('Mina Leitora'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'mina@nostr.br');
      await tester.pump();
      expect(find.text('Mina Leitora'), findsOneWidget);
      expect(find.text('Kael Cultivador'), findsNothing);

      // Cola um npub válido e verifica botão de acesso direto ao perfil
      final npub = Nip19Helper.tryEncodeNpub(_authorPk)!;
      await tester.enterText(find.byType(TextField), npub);
      await tester.pump();
      expect(find.text('Abrir perfil diretamente'), findsOneWidget);

      // Aguarda debounce pendente de 350ms encerrar sem timer pendente
      await tester.pump(const Duration(milliseconds: 400));
    },
  );

  testWidgets(
    'NotificationsScreen displays New Chapters alerts for library works',
    (tester) async {
      final store = SqliteFtsLocalEventStore.inMemory();
      final work = _buildWork(
        'story-work',
        'Chronicles of Dao',
        genres: const [GenreEntity(id: 'murim', name: 'Murim')],
      );
      store.upsertEvent(_makeChapterEvent(work, 12));
      addTearDown(store.dispose);

      final libraryState = LibraryState(
        worksByCategory: {
          ReadingListCategory.reading: [work],
          ReadingListCategory.favorites: [work],
        },
        progressByWorkKey: {
          work.coordinate.toTagValue(): ReadingProgressEntity(
            workCoordinate: work.coordinate,
            lastChapterNumber: '10',
            readChapters: const {'1', '2', '10'},
            updatedAt: DateTime.utc(2026, 12, 1),
          ),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            persistentLocalEventStoreProvider.overrideWithValue(store),
            localEventStoreProvider.overrideWithValue(store),
            nostrDataSourceProvider.overrideWithValue(
              _OfflineNostrDataSource(),
            ),
            authControllerProvider.overrideWith(_SignedOutAuthController.new),
            libraryControllerProvider.overrideWith(
              () => _StubLibraryController(libraryState),
            ),
          ],
          child: const MaterialApp(home: NotificationsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Chronicles of Dao'), findsOneWidget);
      expect(find.textContaining('Cap. 12'), findsOneWidget);
      expect(find.text('Ler'), findsOneWidget);
    },
  );

  testWidgets(
    'ReadingStatsCard renders metrics and opens NIP-51 shareable list sheet',
    (tester) async {
      final work = _buildWork(
        'story-work',
        'Chronicles of Dao',
        genres: const [GenreEntity(id: 'murim', name: 'Murim')],
      );

      final libraryState = LibraryState(
        worksByCategory: {
          ReadingListCategory.reading: [work],
          ReadingListCategory.favorites: [work],
        },
        progressByWorkKey: {
          work.coordinate.toTagValue(): ReadingProgressEntity(
            workCoordinate: work.coordinate,
            lastChapterNumber: '10',
            readChapters: const {'1', '2', '10'},
            updatedAt: DateTime.utc(2026, 12, 1),
          ),
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_SignedOutAuthController.new),
            libraryControllerProvider.overrideWith(
              () => _StubLibraryController(libraryState),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: ReadingStatsCard(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Estatísticas de Leitura'), findsOneWidget);
      expect(find.text('3'), findsOneWidget); // 3 capítulos lidos
      expect(find.text('Murim (1)'), findsOneWidget);

      await tester.tap(find.text('Compartilhar lista'));
      await tester.pumpAndSettle();
      expect(find.text('Compartilhar lista pública (NIP-51)'), findsOneWidget);
      expect(find.text('Publicar no Feed'), findsOneWidget);
    },
  );
}

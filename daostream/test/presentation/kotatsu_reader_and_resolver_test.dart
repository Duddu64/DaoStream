import 'dart:convert';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/services/chapter_page_resolver.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _botPk = DaoStreamCurators.officialBotPubKeyHex;
const _mdWorkUuid = '32d76d19-8a05-4db0-9fc2-e0b0648fe9d0';
const _mdChapterUuid = '11111111-2222-3333-4444-555555555555';

final _soloWork = WorkEntity(
  id: 'mangadex-$_mdWorkUuid',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: _botPk,
    identifier: 'mangadex-$_mdWorkUuid',
  ),
  creatorPubKey: _botPk,
  title: 'Jogador solo',
  workType: WorkType.manhwa,
  readingDirection: ReadingDirection.vertical,
  status: WorkStatus.completed,
  externalIds: const [ExternalId(provider: 'mangadex', value: _mdWorkUuid)],
  updatedAt: DateTime.utc(2026, 12, 10),
);

final _webnovelChapter = ChapterEntity(
  id: 'solo:v1:c1:en',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamChapter,
    pubkey: _botPk,
    identifier: 'solo:v1:c1:en',
  ),
  workCoordinate: _soloWork.coordinate,
  publisherPubKey: _botPk,
  volume: '1',
  chapterNumberRaw: '1',
  chapterNumber: 1,
  title: 'Capítulo 1',
  language: 'en',
  sourceType: ChapterSourceType.officialLink,
  externalUrl: 'https://www.webnovel.com/comic/15227640605485101/45196190333068497',
  publishedAt: DateTime.utc(2026, 12, 10),
);

final _cap2 = ChapterEntity(
  id: 'solo:v1:c2:en',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamChapter,
    pubkey: _botPk,
    identifier: 'solo:v1:c2:en',
  ),
  workCoordinate: _soloWork.coordinate,
  publisherPubKey: _botPk,
  volume: '1',
  chapterNumberRaw: '2',
  chapterNumber: 2,
  title: 'Capítulo 2',
  language: 'en',
  sourceType: ChapterSourceType.officialLink,
  externalUrl: 'https://mangadex.org/chapter/$_mdChapterUuid',
  publishedAt: DateTime.utc(2026, 12, 10),
);

class _FakeResolver implements IChapterPageResolver {
  final List<MediaAsset> pagesToReturn;

  _FakeResolver(this.pagesToReturn);

  @override
  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) => chapter.pages.isEmpty;

  @override
  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) async {
    return ResolvedChapterPages(
      pages: pagesToReturn,
      sourceLabel: dataSaver ? 'MangaDex (Data Saver)' : 'MangaDex (Original)',
    );
  }
}

class _StubLibraryRepo implements ILibraryRepository {
  @override
  Stream<ReadingListEntity> listenToReadingLists(String ownerPubKey) =>
      const Stream<ReadingListEntity>.empty();
  @override
  Future<ReadingListEntity> saveReadingList({
    required ReadingListEntity list,
    required NostrSigner signer,
  }) async => list;
  @override
  Stream<ReadingProgressEntity> listenToReadingProgress(NostrSigner signer) =>
      const Stream<ReadingProgressEntity>.empty();
  @override
  Future<void> saveReadingProgress({
    required ReadingProgressEntity progress,
    required NostrSigner signer,
  }) async {}
  @override
  Stream<MuteListEntity> listenToMuteList(String ownerPubKey) =>
      const Stream<MuteListEntity>.empty();
  @override
  Future<void> saveMuteList({
    required MuteListEntity muteList,
    required NostrSigner signer,
  }) async {}
  @override
  Stream<RelayListEntity> listenToRelayList(String ownerPubKey) =>
      const Stream<RelayListEntity>.empty();
  @override
  Future<void> saveRelayList({
    required List<RelayEntity> relays,
    required NostrSigner signer,
  }) async {}
  @override
  Stream<FollowListEntity> listenToFollowList(String ownerPubKey) =>
      const Stream<FollowListEntity>.empty();
  @override
  Future<void> saveFollowList({
    required FollowListEntity followList,
    required NostrSigner signer,
  }) async {}
  @override
  Future<void> publishDeletion({
    required NostrSigner signer,
    List<String> eventIds = const [],
    List<AddressableCoordinate> coordinates = const [],
    List<int> kinds = const [],
    String reason = '',
  }) async {}
  @override
  Future<void> publishReport({
    required NostrSigner signer,
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
    String details = '',
  }) async {}
}

class _SignedOutAuth extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

void main() {
  test(
    'MangaDexChapterPageResolver resolves hosted fallback chapter for Webnovel-linked work and respects Data Saver',
    () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/manga/$_mdWorkUuid/feed') {
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': _mdChapterUuid,
                  'attributes': {
                    'chapter': '1',
                    'translatedLanguage': 'en',
                    'externalUrl': null,
                    'pages': 2,
                  },
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/at-home/server/$_mdChapterUuid') {
          return http.Response(
            jsonEncode({
              'baseUrl': 'https://uploads.mangadex.org',
              'chapter': {
                'hash': 'abc123',
                'data': ['1.jpg', '2.jpg'],
                'dataSaver': ['1-s.jpg', '2-s.jpg'],
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final resolver = MangaDexChapterPageResolver(client: mockClient);
      expect(
        resolver.canResolveRemotely(work: _soloWork, chapter: _webnovelChapter),
        isTrue,
      );

      final original = await resolver.resolve(
        work: _soloWork,
        chapter: _webnovelChapter,
        dataSaver: false,
      );
      expect(original.hasPages, isTrue);
      expect(original.pages.length, 2);
      expect(
        original.pages.first.url,
        'https://uploads.mangadex.org/data/abc123/1.jpg',
      );
      expect(
        original.pages.first.fallbackUrls,
        contains('https://uploads.mangadex.org/data-saver/abc123/1-s.jpg'),
      );

      final saver = await resolver.resolve(
        work: _soloWork,
        chapter: _webnovelChapter,
        dataSaver: true,
      );
      expect(saver.hasPages, isTrue);
      expect(
        saver.pages.first.url,
        'https://uploads.mangadex.org/data-saver/abc123/1-s.jpg',
      );
      expect(saver.sourceLabel, 'MangaDex (Data Saver)');
    },
  );

  test(
    'ReaderColorSettings builds 20-element matrix only when non-identity and persists in AppPreferencesData',
    () {
      const neutral = ReaderColorSettings();
      expect(neutral.isIdentity, isTrue);
      expect(neutral.buildColorMatrix(), isNull);

      final custom = neutral.copyWith(
        grayscale: true,
        invertColors: true,
        brightness: 0.15,
        contrast: 1.25,
      );
      expect(custom.isIdentity, isFalse);
      final matrix = custom.buildColorMatrix();
      expect(matrix, isNotNull);
      expect(matrix!.length, 20);

      final prefs = AppPreferencesData(
        readerExtra: ReaderExtraPreferences(
          webtoonSidePadding: 0.12,
          dataSaver: true,
          showPersistentFooter: false,
          autoScrollSpeed: 1.8,
          colorSettings: custom,
        ),
      );
      final restored = AppPreferencesData.fromJson(prefs.toJson());
      expect(restored.readerExtra, prefs.readerExtra);
    },
  );

  testWidgets(
    'ReaderScreen resolves pages inside app and exposes Kotatsu modes, color filters, and chapters drawer',
    (tester) async {
      final fakePages = const [
        MediaAsset(url: 'https://uploads.mangadex.org/data/abc/1.jpg'),
        MediaAsset(url: 'https://uploads.mangadex.org/data/abc/2.jpg'),
        MediaAsset(url: 'https://uploads.mangadex.org/data/abc/3.jpg'),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cachePersistenceProvider.overrideWithValue(MemoryCachePersistence()),
            libraryPersistenceProvider.overrideWithValue(
              MemoryCachePersistence(),
            ),
            appPreferencesPersistenceProvider.overrideWithValue(
              MemoryCachePersistence(),
            ),
            libraryRepositoryProvider.overrideWithValue(_StubLibraryRepo()),
            authControllerProvider.overrideWith(_SignedOutAuth.new),
            chapterPageResolverProvider.overrideWithValue(
              _FakeResolver(fakePages),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: ReaderScreen(
              work: _soloWork,
              chapter: _webnovelChapter,
              allChapters: [_webnovelChapter, _cap2],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Resolveu páginas dentro do app (não caiu na tela externa!).
      expect(find.text('Capítulo disponível em fonte oficial'), findsNothing);
      expect(find.text('1/3'), findsOneWidget);
      expect(find.byTooltip('Iniciar auto-scroll'), findsOneWidget);

      // Abre lista rápida de capítulos dentro do leitor.
      await tester.tap(find.byTooltip('Lista de capítulos'));
      await tester.pumpAndSettle();
      expect(find.text('Capítulos (2)'), findsOneWidget);
      Navigator.of(tester.element(find.text('Capítulos (2)'))).pop();
      await tester.pumpAndSettle();

      // Abre configurações do leitor estilo Kotatsu e ativa Página Dupla + Escala de cinza.
      await tester.tap(find.byTooltip('Configurações do leitor'));
      await tester.pumpAndSettle();
      expect(find.text('Página Dupla (RTL)'), findsOneWidget);

      await tester.tap(find.text('Página Dupla (RTL)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Página Dupla (RTL)'), findsWidgets);

      await tester.ensureVisible(find.text('Escala de cinza'));
      await tester.tap(find.text('Escala de cinza'));
      await tester.pumpAndSettle();

      // Fecha sheet e confirma que o ColorFiltered foi aplicado ao leitor.
      Navigator.of(tester.element(find.text('Configurações do leitor'))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ColorFiltered), findsWidgets);
    },
  );
}

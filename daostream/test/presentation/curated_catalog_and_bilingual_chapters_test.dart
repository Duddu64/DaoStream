import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/catalog_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/catalog_screen.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/screens/work_detail_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/utils/chapter_grouping.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _botPk = DaoStreamCurators.officialBotPubKeyHex;
const _indiePk =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

final _curatedWork = WorkEntity(
  id: 'tower-of-god',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: _botPk,
    identifier: 'tower-of-god',
  ),
  creatorPubKey: _botPk,
  title: 'Tower of God',
  workType: WorkType.manhwa,
  readingDirection: ReadingDirection.vertical,
  status: WorkStatus.ongoing,
  summary: 'Obra curada pelo bot oficial.',
  updatedAt: DateTime.utc(2026, 12, 10),
);

final _indieWork = WorkEntity(
  id: 'indie-dao-tale',
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: _indiePk,
    identifier: 'indie-dao-tale',
  ),
  creatorPubKey: _indiePk,
  title: 'Indie Dao Tale',
  workType: WorkType.manga,
  readingDirection: ReadingDirection.rtl,
  status: WorkStatus.ongoing,
  summary: 'Obra independente da comunidade.',
  updatedAt: DateTime.utc(2026, 12, 9),
);

ChapterEntity _makeChapter({
  required String id,
  required String numRaw,
  required double numVal,
  required String title,
  required String lang,
}) {
  return ChapterEntity(
    id: id,
    coordinate: AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: _botPk,
      identifier: id,
    ),
    workCoordinate: _curatedWork.coordinate,
    publisherPubKey: _botPk,
    volume: '1',
    chapterNumberRaw: numRaw,
    chapterNumber: numVal,
    title: title,
    language: lang,
    sourceType: ChapterSourceType.officialLink,
    externalUrl: 'https://example.org/$id',
    publishedAt: DateTime.utc(2026, 12, 10),
  );
}

final _bilingualChapters = <ChapterEntity>[
  _makeChapter(
    id: 'tower-of-god:v1:c1:en',
    numRaw: '1',
    numVal: 1,
    title: 'Headon Floor',
    lang: 'en',
  ),
  _makeChapter(
    id: 'tower-of-god:v1:c1:pt-BR',
    numRaw: '1',
    numVal: 1,
    title: 'Andar de Headon',
    lang: 'pt-BR',
  ),
  _makeChapter(
    id: 'tower-of-god:v1:c2:en',
    numRaw: '2',
    numVal: 2,
    title: 'The Test',
    lang: 'en',
  ),
  _makeChapter(
    id: 'tower-of-god:v1:c2:pt-BR',
    numRaw: '2',
    numVal: 2,
    title: 'O Teste',
    lang: 'pt-BR',
  ),
];

class _StubWorkRepo implements IWorkRepository {
  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) => Stream.fromIterable([_curatedWork, _indieWork]);

  @override
  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) => [_curatedWork, _indieWork];

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => Stream.fromIterable(_bilingualChapters);

  @override
  Stream<ReviewEntity> listenToReviews(AddressableCoordinate workCoordinate) =>
      const Stream<ReviewEntity>.empty();

  @override
  ({double average, int count}) getRatingSummary(
    AddressableCoordinate workCoordinate,
  ) => (average: 0, count: 0);

  @override
  Stream<ChapterCommentEntity> listenToComments(
    AddressableCoordinate rootAddress,
  ) => const Stream<ChapterCommentEntity>.empty();

  @override
  Future<WorkEntity> publishWork({
    required WorkEntity work,
    required NostrSigner signer,
  }) async => work;

  @override
  Future<ChapterEntity> publishChapter({
    required ChapterEntity chapter,
    required NostrSigner signer,
  }) async => chapter;

  @override
  Future<ReviewEntity> publishReview({
    required ReviewEntity review,
    required NostrSigner signer,
  }) async => review;

  @override
  Future<ChapterCommentEntity> publishComment({
    required AddressableCoordinate rootAddress,
    required String content,
    required NostrSigner signer,
    String? parentEventId,
    String? parentAuthorPubKey,
    String? spoilerWarning,
  }) => throw UnimplementedError();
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
  test('Default relays & Blossom servers use active public endpoints with custom override support and official curator', () {
    expect(NostrRelayConfig.defaultRelays, const [
      'wss://relay.primal.net',
      'wss://nos.lol',
      'wss://nostr.mom',
    ]);
    expect(AppConfig.defaultBlossomServers, const [
      'https://blossom.primal.net',
      'https://cdn.satellite.earth',
    ]);
    final custom = AppConfig.fromValues(
      envName: 'prod',
      relaysCsv: 'wss://relay.daostream.app,wss://relay.primal.net',
      blossomCsv: 'https://blossom.daostream.app,https://blossom.primal.net',
    );
    expect(custom.bootstrapRelays.first, 'wss://relay.daostream.app');
    expect(custom.blossomServers.first, 'https://blossom.daostream.app');
    expect(
      DaoStreamCurators.isOfficialCurator(
        '6c016bf48f3e70a631d38986bf6ee6dbdc6a519e08cecb84360456496cbd8b9d',
      ),
      isTrue,
    );
    expect(DaoStreamCurators.isOfficialCurator(_indiePk), isFalse);
  });

  test('Bilingual chapter grouping deduplicates by chapter number and preserves language navigation', () {
    final langs = extractAvailableChapterLanguages(_bilingualChapters);
    expect(langs, const ['pt-br', 'en']);

    final groups = groupChaptersByNumber(_bilingualChapters);
    expect(groups.length, 2);
    expect(groups.first.chapterNumberRaw, '1');
    expect(groups.first.isMultilingual, isTrue);
    expect(groups.first.preferredTranslation().language, 'pt-BR');
    expect(groups.first.preferredTranslation(preferredLangKey: 'en').language, 'en');

    final cap1Pt = _bilingualChapters[1];
    final cap1En = _bilingualChapters[0];
    final nextAfterPt = findAdjacentChapterForLanguage(
      _bilingualChapters,
      cap1Pt,
      1,
    );
    final nextAfterEn = findAdjacentChapterForLanguage(
      _bilingualChapters,
      cap1En,
      1,
    );

    expect(nextAfterPt?.id, 'tower-of-god:v1:c2:pt-BR');
    expect(nextAfterEn?.id, 'tower-of-god:v1:c2:en');

    final alts = findAlternativeTranslations(_bilingualChapters, cap1Pt);
    expect(alts.map((c) => c.language).toList(), const ['pt-BR', 'en']);
  });

  testWidgets(
    'CatalogScreen filters official curated works and WorkDetailScreen groups bilingual chapters with Reader switcher',
    (tester) async {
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
            workRepositoryProvider.overrideWithValue(_StubWorkRepo()),
            libraryRepositoryProvider.overrideWithValue(_StubLibraryRepo()),
            authControllerProvider.overrideWith(_SignedOutAuth.new),
            catalogInitialTimeoutProvider.overrideWithValue(
              const Duration(milliseconds: 10),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const CatalogScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tower of God'), findsOneWidget);
      expect(find.text('Indie Dao Tale'), findsOneWidget);
      expect(find.text('Curado'), findsOneWidget);

      // Filtra apenas obras curadas pelo bot oficial.
      await tester.tap(find.text('Curado'));
      await tester.pumpAndSettle();

      expect(find.text('Tower of God'), findsOneWidget);
      expect(find.text('Indie Dao Tale'), findsNothing);

      // Abre detalhes da obra curada.
      await tester.tap(find.text('Tower of God'));
      await tester.pumpAndSettle();

      expect(find.byType(WorkDetailScreen), findsOneWidget);
      expect(find.text('Curadoria Oficial'), findsOneWidget);

      // Capítulos bilíngues agrupados: 2 grupos com filtro Todos (2), PT-BR (2), EN (2).
      expect(find.text('Todos (2)'), findsOneWidget);
      expect(find.text('PT-BR (2)'), findsOneWidget);
      expect(find.text('EN (2)'), findsOneWidget);
      expect(find.text('Cap. 1 — Andar de Headon'), findsOneWidget);

      // Filtra por EN e verifica título em inglês.
      await tester.tap(find.text('EN (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Cap. 1 — Headon Floor'), findsOneWidget);

      // Abre Cap. 1 em EN no ReaderScreen e verifica seletor de idioma no topo.
      await tester.tap(find.text('Cap. 1 — Headon Floor'));
      await tester.pumpAndSettle();

      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(find.byTooltip('Trocar idioma do capítulo'), findsOneWidget);
    },
  );
}

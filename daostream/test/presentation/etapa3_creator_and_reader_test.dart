import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/services/blossom_client.dart';
import 'package:daostream/data/services/external_url_launcher.dart';
import 'package:daostream/data/services/local_file_reader.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/publish_chapter_screen.dart';
import 'package:daostream/presentation/screens/publish_work_screen.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/screens/work_detail_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/widgets/blossom_upload_dialog.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedInAuth extends AuthController {
  final NostrSigner signer;
  final String pubKeyHex;

  _SignedInAuth(this.signer, this.pubKeyHex);

  @override
  Future<AuthSessionState> build() async =>
      AuthSessionState(signer: signer, pubKeyHex: pubKeyHex);
}

class _SpyWorkRepository implements IWorkRepository {
  final List<ChapterEntity> chapters;
  final List<WorkEntity> publishedWorks = [];
  final List<ChapterEntity> publishedChapters = [];

  _SpyWorkRepository({this.chapters = const []});

  @override
  Stream<WorkEntity> listenToWorks({
    List<String>? genreSlugs,
    int limit = 50,
    DateTime? since,
    DateTime? until,
    String? search,
  }) => const Stream<WorkEntity>.empty();

  @override
  List<WorkEntity> searchLocalWorks({
    String? query,
    WorkType? workType,
    String? genreSlug,
    WorkStatus? status,
    bool includeNsfw = false,
  }) => const [];

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => Stream<ChapterEntity>.value(chapters.first);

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
  }) async {
    publishedWorks.add(work);
    return work;
  }

  @override
  Future<ChapterEntity> publishChapter({
    required ChapterEntity chapter,
    required NostrSigner signer,
  }) async {
    publishedChapters.add(chapter);
    return chapter;
  }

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
  }) async => throw UnimplementedError();
}

Uint8List _fakePngBytes(int seed) => Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
  0x00, 0x00, 0x00, seed, 0x49, 0x48, 0x44, 0x52,
]);

void main() {
  final nostr = Nostr.instance;
  final creatorKeys = nostr.services.keys.generateKeyPair();
  final creatorSigner = LocalNostrSigner(creatorKeys);
  final creatorPk = creatorKeys.public.toLowerCase();

  final originalWork = WorkEntity(
    id: 'my-original-slug',
    coordinate: AddressableCoordinate(
      kind: NostrKinds.daoStreamWork,
      pubkey: creatorPk,
      identifier: 'my-original-slug',
    ),
    creatorPubKey: creatorPk,
    title: 'Original Webtoon',
    workType: WorkType.webtoon,
    readingDirection: ReadingDirection.ltr,
    summary: 'Uma sinopse original suficientemente longa para validação.',
    officialLinks: const ['https://mangaplus.shueisha.co.jp/titles/1001'],
    updatedAt: DateTime.utc(2026, 12, 6),
  );

  final existingChapter = ChapterEntity(
    id: 'my-original-slug:v0:c1:pt-BR',
    coordinate: AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: creatorPk,
      identifier: 'my-original-slug:v0:c1:pt-BR',
    ),
    workCoordinate: originalWork.coordinate,
    publisherPubKey: creatorPk,
    chapterNumberRaw: '1',
    chapterNumber: 1,
    title: 'Prólogo',
    language: 'pt-BR',
    sourceType: ChapterSourceType.creatorOriginal,
    pages: const [
      MediaAsset(url: 'https://cdn.example.com/p1.webp'),
      MediaAsset(url: 'https://cdn.example.com/p2.webp'),
      MediaAsset(url: 'https://cdn.example.com/p3.webp'),
    ],
    publishedAt: DateTime.utc(2026, 12, 6),
  );

  group('Etapa 3 — Creator UX & Reader Refinements', () {
    testWidgets(
      'BlossomUploadDialog sorts naturally and uploads multiple picked images in batch',
      (tester) async {
        final png2 = _fakePngBytes(2);
        final png10 = _fakePngBytes(10);
        final sha2 = sha256.convert(png2).toString();
        final sha10 = sha256.convert(png10).toString();

        final mockHttp = MockClient((request) async {
          final hash = sha256.convert(request.bodyBytes).toString();
          return http.Response(
            jsonEncode({
              'url': 'https://blossom.daostream.org/$hash.png',
              'sha256': hash,
              'size': request.bodyBytes.length,
              'type': 'image/png',
            }),
            200,
          );
        });

        List<MediaAsset>? returnedAssets;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(creatorSigner, creatorPk),
              ),
              blossomClientProvider.overrideWithValue(
                BlossomClient(httpClient: mockHttp),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Builder(
                builder: (context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () async {
                      returnedAssets = await showDialog<List<MediaAsset>>(
                        context: context,
                        builder: (_) => BlossomUploadDialog(
                          title: 'Upload em lote',
                          allowMultiple: true,
                          imagePicker: ({required bool allowMultiple}) async => [
                            validateImageBytes(png10, fileName: 'page_10.png'),
                            validateImageBytes(png2, fileName: 'page_2.png'),
                          ],
                        ),
                      );
                    },
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Abrir'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Selecionar imagens em lote'));
        await tester.pumpAndSettle();

        expect(find.text('page_2.png'), findsOneWidget);
        expect(find.text('page_10.png'), findsOneWidget);

        await tester.tap(find.text('Enviar 2 via Blossom'));
        await tester.pumpAndSettle();

        expect(returnedAssets, isNotNull);
        expect(returnedAssets!.length, 2);
        // page_2.png deve ter sido ordenada antes de page_10.png
        expect(returnedAssets![0].sha256, sha2);
        expect(returnedAssets![1].sha256, sha10);
      },
    );

    testWidgets(
      'PublishWorkScreen edits an existing work preserving its exact d-tag',
      (tester) async {
        final spyRepo = _SpyWorkRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(creatorSigner, creatorPk),
              ),
              workRepositoryProvider.overrideWithValue(spyRepo),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: PublishWorkScreen(existingWork: originalWork),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Editar Obra (kind 35001)'), findsOneWidget);
        expect(find.text('Original Webtoon'), findsOneWidget);

        await tester.enterText(
          find.byType(TextFormField).first,
          'Original Webtoon Remastered',
        );

        final saveBtn = find.text('Salvar alterações');
        await tester.scrollUntilVisible(
          saveBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(spyRepo.publishedWorks.length, 1);
        final saved = spyRepo.publishedWorks.first;
        expect(saved.title, 'Original Webtoon Remastered');
        expect(saved.coordinate.identifier, 'my-original-slug');
      },
    );

    testWidgets(
      'PublishChapterScreen edits an existing chapter preserving d-tag and reordering pages',
      (tester) async {
        final spyRepo = _SpyWorkRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(creatorSigner, creatorPk),
              ),
              workRepositoryProvider.overrideWithValue(spyRepo),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: PublishChapterScreen(
                work: originalWork,
                existingChapter: existingChapter,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Editar Cap. 1 — Original Webtoon'), findsOneWidget);

        final p2Tile = find.text('https://cdn.example.com/p2.webp');
        await tester.scrollUntilVisible(
          p2Tile,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        final moveUpBtn = find.byTooltip('Mover para cima').first;
        await tester.ensureVisible(moveUpBtn);
        await tester.tap(moveUpBtn);
        await tester.pumpAndSettle();

        final saveBtn = find.text('Salvar capítulo');
        await tester.scrollUntilVisible(
          saveBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(spyRepo.publishedChapters.length, 1);
        final saved = spyRepo.publishedChapters.first;
        expect(saved.coordinate.identifier, existingChapter.coordinate.identifier);
        expect(saved.pages[0].url, 'https://cdn.example.com/p2.webp');
        expect(saved.pages[1].url, 'https://cdn.example.com/p1.webp');
      },
    );

    testWidgets(
      'WorkDetailScreen shows creator edit controls and opens official link safely',
      (tester) async {
        final launchedUrls = <String>[];
        final spyRepo = _SpyWorkRepository(chapters: [existingChapter]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(
                () => _SignedInAuth(creatorSigner, creatorPk),
              ),
              workRepositoryProvider.overrideWithValue(spyRepo),
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              appPreferencesPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
              safeUrlLauncherProvider.overrideWithValue((url) async {
                launchedUrls.add(url);
                return true;
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: WorkDetailScreen(work: originalWork),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byTooltip('Editar obra (kind 35001)'), findsOneWidget);
        expect(find.byTooltip('Editar capítulo (kind 35002)'), findsOneWidget);
        expect(find.text('Site oficial'), findsOneWidget);

        await tester.tap(find.text('Site oficial'));
        await tester.pumpAndSettle();

        expect(
          launchedUrls,
          equals(['https://mangaplus.shueisha.co.jp/titles/1001']),
        );
      },
    );

    testWidgets(
      'ReaderScreen navigates via tap zones and toggles double-tap zoom',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              appPreferencesPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              localEventStoreProvider.overrideWithValue(
                IndexedLocalEventStore(),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: ReaderScreen(
                work: originalWork,
                chapter: existingChapter,
                allChapters: [existingChapter],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1/3'), findsOneWidget);

        final size = tester.getSize(find.byType(ReaderScreen));
        // Zona direita (85%) -> avança para página 2/3 no modo LTR
        await tester.tapAt(Offset(size.width * 0.85, size.height * 0.5));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('2/3'), findsOneWidget);

        // Zona esquerda (15%) -> volta para página 1/3
        await tester.tapAt(Offset(size.width * 0.15, size.height * 0.5));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('1/3'), findsOneWidget);

        // Duplo-toque no centro -> ativa zoom (> 2x)
        final center = Offset(size.width * 0.5, size.height * 0.5);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pumpAndSettle();

        final viewerAfterZoom = tester.widget<InteractiveViewer>(
          find.byType(InteractiveViewer).first,
        );
        expect(
          viewerAfterZoom.transformationController!.value.getMaxScaleOnAxis(),
          greaterThan(2.0),
        );

        // Segundo duplo-toque -> reseta zoom para 1.0x
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        expect(
          viewerAfterZoom.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(1.0, 0.01),
        );
      },
    );

    testWidgets(
      'ReaderScreen opens external official chapter link via safeUrlLauncherProvider',
      (tester) async {
        final launchedUrls = <String>[];
        final officialChapter = ChapterEntity(
          id: 'off-1',
          coordinate: AddressableCoordinate(
            kind: NostrKinds.daoStreamChapter,
            pubkey: creatorPk,
            identifier: 'off-1',
          ),
          workCoordinate: originalWork.coordinate,
          publisherPubKey: creatorPk,
          chapterNumberRaw: '2',
          chapterNumber: 2,
          title: 'Capítulo Oficial',
          language: 'pt-BR',
          sourceType: ChapterSourceType.officialLink,
          externalUrl: 'https://mangaplus.shueisha.co.jp/viewer/999',
          publishedAt: DateTime.utc(2026, 12, 6),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              libraryPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              appPreferencesPersistenceProvider.overrideWithValue(
                MemoryCachePersistence(),
              ),
              safeUrlLauncherProvider.overrideWithValue((url) async {
                launchedUrls.add(url);
                return true;
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: ReaderScreen(work: originalWork, chapter: officialChapter),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir no site oficial'));
        await tester.pumpAndSettle();

        expect(
          launchedUrls,
          equals(['https://mangaplus.shueisha.co.jp/viewer/999']),
        );
      },
    );
  });
}

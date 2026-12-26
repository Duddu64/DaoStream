import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/chapter_comment.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/review.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/repositories/profile_repository.dart';
import 'package:daostream/domain/repositories/work_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/catalog_controller.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/theme_controller.dart';
import 'package:daostream/presentation/screens/app_shell.dart';
import 'package:daostream/presentation/screens/settings_screen.dart';
import 'package:daostream/presentation/screens/theme_factory_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/theme/theme_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyFeedRepo implements IFeedRepository {
  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => const Stream<PostEntity>.empty();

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
  }) async => parentPost;
}

class _EmptyWorkRepo implements IWorkRepository {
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
  }) => const <WorkEntity>[];

  @override
  Stream<ChapterEntity> listenToChapters(
    AddressableCoordinate workCoordinate, {
    String? language,
  }) => const Stream<ChapterEntity>.empty();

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

class _EmptyProfileRepo implements IProfileRepository {
  @override
  UserProfileEntity? getCachedProfile(String pubkey) => null;

  @override
  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys) =>
      const Stream<UserProfileEntity>.empty();

  @override
  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile) async =>
      profile;
}

class _EmptyLibraryRepo implements ILibraryRepository {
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
    'DaoThemeConfig round-trips JSON export/import and persists via AppPreferencesController',
    () async {
      final memory = MemoryCachePersistence();
      final phantomPreset = DaoThemePresets.all.firstWhere(
        (p) => p.id == 'phantom_spirit',
      );

      final custom = phantomPreset.config.copyWith(
        mode: AppThemeMode.amoled,
        primaryColorValue: const Color(0xFF8B5CF6).toARGB32(),
        secondaryColorValue: const Color(0xFFE5B94C).toARGB32(),
        iconPack: DaoIconPack.arcane,
        wallpaperDim: 0.62,
        surfaceOpacity: 0.84,
      );

      final encoded = custom.toEncodedJson();
      final decoded = DaoThemeConfig.tryFromEncodedJson(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.presetId, 'phantom_spirit');
      expect(decoded.primaryColorValue, custom.primaryColorValue);
      expect(decoded.secondaryColorValue, custom.secondaryColorValue);
      expect(decoded.iconPack, DaoIconPack.arcane);
      expect(decoded.wallpaperType, WallpaperSourceType.asset);
      expect(decoded.wallpaperValue, DaoThemePresets.phantomGengarAsset);
      expect(decoded.wallpaperDim, closeTo(0.62, 0.001));
      expect(decoded.surfaceOpacity, closeTo(0.84, 0.001));

      final c1 = ProviderContainer(
        overrides: [
          appPreferencesPersistenceProvider.overrideWithValue(memory),
        ],
      );
      addTearDown(c1.dispose);

      await c1.read(appPreferencesProvider.notifier).hydrate();
      await c1.read(daoThemeConfigProvider.notifier).setConfig(custom);

      // Novo container simulando reinício do app com a mesma persistência.
      final c2 = ProviderContainer(
        overrides: [
          appPreferencesPersistenceProvider.overrideWithValue(memory),
        ],
      );
      addTearDown(c2.dispose);

      await c2.read(appPreferencesProvider.notifier).hydrate();
      final restored = c2.read(daoThemeConfigProvider);
      expect(restored.presetId, 'phantom_spirit');
      expect(restored.secondaryColorValue, custom.secondaryColorValue);
      expect(restored.iconPack, DaoIconPack.arcane);
      expect(restored.wallpaperValue, DaoThemePresets.phantomGengarAsset);
      expect(c2.read(appThemeModeProvider), AppThemeMode.amoled);
    },
  );

  testWidgets(
    'ThemeFactoryScreen applies Phantom Spirit preset and switches icon pack',
    (tester) async {
      final memory = MemoryCachePersistence();
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cachePersistenceProvider.overrideWithValue(MemoryCachePersistence()),
            libraryPersistenceProvider.overrideWithValue(
              MemoryCachePersistence(),
            ),
            appPreferencesPersistenceProvider.overrideWithValue(memory),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              final cfg = ref.watch(daoThemeConfigProvider);
              return MaterialApp(
                theme: cfg.buildThemeData(brightness: Brightness.dark),
                home: const ThemeFactoryScreen(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Theme Factory'), findsOneWidget);
      expect(find.text('Phantom Spirit'), findsOneWidget);

      await tester.tap(find.text('Phantom Spirit'));
      await tester.pumpAndSettle();

      final afterPreset = container.read(daoThemeConfigProvider);
      expect(afterPreset.presetId, 'phantom_spirit');
      expect(afterPreset.iconPack, DaoIconPack.arcane);
      expect(afterPreset.wallpaperType, WallpaperSourceType.asset);
      expect(afterPreset.wallpaperValue, DaoThemePresets.phantomGengarAsset);

      // Rola até os pacotes de ícones e troca para Editorial Sharp.
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Editorial Sharp'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Editorial Sharp'));
      await tester.pumpAndSettle();

      expect(container.read(daoThemeConfigProvider).iconPack, DaoIconPack.sharp);
      expect(container.read(daoIconsProvider).pack, DaoIconPack.sharp);
    },
  );

  testWidgets(
    'Instagram wireframe: AppShell Criar modal, Feed Stories, and Profile -> ThemeFactory/Settings',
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
            feedRepositoryProvider.overrideWithValue(_EmptyFeedRepo()),
            workRepositoryProvider.overrideWithValue(_EmptyWorkRepo()),
            profileRepositoryProvider.overrideWithValue(_EmptyProfileRepo()),
            libraryRepositoryProvider.overrideWithValue(_EmptyLibraryRepo()),
            authControllerProvider.overrideWith(_SignedOutAuth.new),
            feedInitialTimeoutProvider.overrideWithValue(
              const Duration(milliseconds: 10),
            ),
            catalogInitialTimeoutProvider.overrideWithValue(
              const Duration(milliseconds: 10),
            ),
          ],
          child: MaterialApp(theme: AppTheme.dark(), home: const AppShell()),
        ),
      );
      await tester.pumpAndSettle();

      // Feed tem Stories bar com atalho "Postar".
      expect(find.text('DaoStream'), findsOneWidget);
      expect(find.text('Postar'), findsOneWidget);

      // Botão central "Criar" abre modal unificado de criação.
      await tester.tap(find.text('Criar'));
      await tester.pumpAndSettle();
      expect(find.text('Novo post no Feed'), findsOneWidget);
      expect(find.text('Publicar nova obra'), findsOneWidget);

      // Fecha modal e vai para Perfil -> Theme Factory -> Settings.
      Navigator.of(tester.element(find.text('Novo post no Feed'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Perfil'));
      await tester.pumpAndSettle();
      expect(find.text('Explorar Theme Factory'), findsOneWidget);

      await tester.tap(find.text('Explorar Theme Factory'));
      await tester.pumpAndSettle();
      expect(find.byType(ThemeFactoryScreen), findsOneWidget);

      Navigator.of(tester.element(find.byType(ThemeFactoryScreen))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Configurações'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    },
  );
}

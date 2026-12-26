import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/datasources/sqlite_local_event_store.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/entities/legal_policy.dart';
import 'package:daostream/domain/entities/moderation.dart';
import 'package:daostream/domain/entities/post.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/relay_status.dart';
import 'package:daostream/domain/entities/tag.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/repositories/feed_repository.dart';
import 'package:daostream/domain/repositories/library_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/feed_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/screens/legal_documents_screen.dart';
import 'package:daostream/presentation/screens/settings_screen.dart';
import 'package:daostream/presentation/widgets/report_content_sheet.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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

class _AuthedController extends AuthController {
  final AuthSessionState _session;
  _AuthedController(this._session);

  @override
  Future<AuthSessionState> build() async => _session;
}

class _FakeLibraryRepo implements ILibraryRepository {
  ReportCategory? lastReportCategory;
  String? lastReportDetails;
  String? lastReportEventId;

  @override
  Future<void> publishReport({
    required NostrSigner signer,
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
    String details = '',
  }) async {
    lastReportCategory = category;
    lastReportDetails = details;
    lastReportEventId = targetEventId;
  }

  @override
  Future<void> saveMuteList({
    required MuteListEntity muteList,
    required NostrSigner signer,
  }) async {}

  @override
  Stream<MuteListEntity> listenToMuteList(String ownerPubKey) =>
      const Stream.empty();

  @override
  Stream<ReadingListEntity> listenToReadingLists(String ownerPubKey) =>
      const Stream.empty();

  @override
  Future<ReadingListEntity> saveReadingList({
    required ReadingListEntity list,
    required NostrSigner signer,
  }) async => list;

  @override
  Stream<ReadingProgressEntity> listenToReadingProgress(NostrSigner signer) =>
      const Stream.empty();

  @override
  Future<void> saveReadingProgress({
    required ReadingProgressEntity progress,
    required NostrSigner signer,
  }) async {}

  @override
  Stream<RelayListEntity> listenToRelayList(String ownerPubKey) =>
      const Stream.empty();

  @override
  Future<void> saveRelayList({
    required List<RelayEntity> relays,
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
  Stream<FollowListEntity> listenToFollowList(String ownerPubKey) =>
      const Stream.empty();

  @override
  Future<void> saveFollowList({
    required FollowListEntity followList,
    required NostrSigner signer,
  }) async {}
}

class _FakeFeedRepo implements IFeedRepository {
  final List<PostEntity> posts;
  _FakeFeedRepo(this.posts);

  @override
  Stream<PostEntity> listenToManhuaFeed({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => Stream<PostEntity>.fromIterable(posts);

  @override
  Stream<PostEntity> listenToFollowingFeed({
    required List<String> authors,
    int limit = 50,
    DateTime? until,
    MuteListEntity? activeMuteList,
  }) => const Stream.empty();

  @override
  Stream<PostEntity> listenToThreadReplies(
    String rootEventId, {
    int limit = 100,
    MuteListEntity? activeMuteList,
  }) => const Stream.empty();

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
  }) => throw UnimplementedError();
}

void main() {
  test('AppPreferencesStore persists legal consent, age18+ and mutedWords', () async {
    final store = AppPreferencesStore(persistence: _InMemoryPersistence());
    final initial = await store.load();
    expect(initial.hasAcceptedCurrentLegal, isFalse);
    expect(initial.ageVerified18Plus, isFalse);
    expect(initial.mutedWords, isEmpty);

    final updated = initial.copyWith(
      acceptedLegalVersion: LegalPolicies.currentVersion,
      acceptedLegalAt: DateTime.utc(2026, 12, 22),
      ageVerified18Plus: true,
      includeNsfw: true,
      mutedWords: const {'SpoilerPesado', 'aposta'},
    );
    await store.save(updated);

    final reloaded = await store.load();
    expect(reloaded.hasAcceptedCurrentLegal, isTrue);
    expect(reloaded.ageVerified18Plus, isTrue);
    expect(reloaded.includeNsfw, isTrue);
    expect(reloaded.mutedWords, containsAll(const ['spoilerpesado', 'aposta']));
  });

  testWidgets(
    'LegalDocumentsScreen renders all 4 policy tabs and persists acceptance',
    (tester) async {
      final persistence = _InMemoryPersistence();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appPreferencesPersistenceProvider.overrideWithValue(persistence),
          ],
          child: const MaterialApp(home: LegalDocumentsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Termos de Uso'), findsOneWidget);
      expect(find.text('Privacidade (LGPD)'), findsOneWidget);
      expect(find.text('Diretrizes & Vídeos'), findsOneWidget);
      expect(find.text('Direitos Autorais (DMCA)'), findsOneWidget);
      expect(find.text('1. Cliente NOSTR Descentralizado'), findsOneWidget);

      await tester.tap(find.text('Li e concordo com os Termos e Políticas'));
      await tester.pumpAndSettle();

      expect(
        find.text('Termos e Políticas v${LegalPolicies.currentVersion} aceitos'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'SettingsScreen requires explicit 18+ confirmation before enabling NSFW',
    (tester) async {
      final store = SqliteFtsLocalEventStore.inMemory();
      final persistence = _InMemoryPersistence();
      addTearDown(store.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            persistentLocalEventStoreProvider.overrideWithValue(store),
            localEventStoreProvider.overrideWithValue(store),
            appPreferencesPersistenceProvider.overrideWithValue(persistence),
            authControllerProvider.overrideWith(
              () => _AuthedController(const AuthSessionState.signedOut()),
            ),
          ],
          child: const MaterialApp(
            locale: Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nsfwSwitch = find.text('Exibir obras sensíveis / NSFW no catálogo');
      await tester.ensureVisible(nsfwSwitch);
      await tester.pumpAndSettle();
      await tester.tap(nsfwSwitch);
      await tester.pumpAndSettle();

      // Exige diálogo de verificação de maioridade
      expect(find.text('Verificação de Idade (18+)'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(container.read(appPreferencesProvider).includeNsfw, isFalse);

      // Agora confirma 18+
      await tester.tap(nsfwSwitch);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tenho 18+ e confirmar'));
      await tester.pumpAndSettle();

      final prefs = container.read(appPreferencesProvider);
      expect(prefs.includeNsfw, isTrue);
      expect(prefs.ageVerified18Plus, isTrue);
    },
  );

  testWidgets(
    'showReportContentSheet publishes categorized NIP-56 report with details',
    (tester) async {
      final keyPair = Nostr.instance.services.keys.generateKeyPair();
      final signer = LocalNostrSigner(keyPair);
      final fakeLib = _FakeLibraryRepo();
      ReportSubmissionResult? captured;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryRepositoryProvider.overrideWithValue(fakeLib),
            authControllerProvider.overrideWith(
              () => _AuthedController(
                AuthSessionState(
                  signer: signer,
                  pubKeyHex: keyPair.public,
                  source: SignerSource.localVault,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    captured = await showReportContentSheet(
                      context,
                      targetLabel: 'post',
                      targetPubKey: 'b' * 64,
                      targetEventId: 'e' * 64,
                    );
                  },
                  child: const Text('Abrir denúncia'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir denúncia'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('NSFW / Conteúdo adulto sem aviso'));
      await tester.enterText(
        find.byType(TextField),
        'Sem tag content-warning',
      );
      await tester.ensureVisible(find.text('Enviar denúncia'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enviar denúncia'));
      await tester.pumpAndSettle();

      expect(fakeLib.lastReportCategory, ReportCategory.nudity);
      expect(fakeLib.lastReportDetails, 'Sem tag content-warning');
      expect(fakeLib.lastReportEventId, 'e' * 64);
      expect(captured?.alsoMuteAuthor, isTrue);
    },
  );

  test('ManhuaFeedNotifier hides posts matching mutedWords', () async {
    final postOk = PostEntity(
      id: '1' * 64,
      authorPubKey: 'a' * 64,
      content: 'Capítulo 10 incrível de Solo Leveling!',
      createdAt: DateTime.utc(2026, 12, 22, 12),
      tags: const [TagEntity(id: 'manhwa', name: 'manhwa')],
    );
    final postMuted = PostEntity(
      id: '2' * 64,
      authorPubKey: 'b' * 64,
      content: 'Promoção suspeita de aposta esportiva aqui',
      createdAt: DateTime.utc(2026, 12, 22, 13),
      tags: const [TagEntity(id: 'manhua', name: 'manhua')],
    );

    final container = ProviderContainer(
      overrides: [
        feedRepositoryProvider.overrideWithValue(
          _FakeFeedRepo([postOk, postMuted]),
        ),
        appPreferencesPersistenceProvider.overrideWithValue(
          _InMemoryPersistence(),
        ),
        feedInitialTimeoutProvider.overrideWithValue(
          const Duration(milliseconds: 50),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(appPreferencesProvider.notifier).addMutedWord('aposta');
    final posts = await container.read(manhuaFeedProvider.future);
    expect(posts.map((p) => p.id), [postOk.id]);
  });
}

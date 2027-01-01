import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/data/datasources/app_preferences_store.dart';
import 'package:daostream/data/datasources/cache_persistence.dart';
import 'package:daostream/data/datasources/library_local_store.dart';
import 'package:daostream/data/services/daostream_backup_service.dart';
import 'package:daostream/domain/entities/reading_list.dart';
import 'package:daostream/domain/entities/reading_progress.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/library_controller.dart';
import 'package:daostream/presentation/controllers/page_bookmarks_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/reading_streak_controller.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:daostream/presentation/theme/theme_factory.dart';
import 'package:daostream/presentation/widgets/backup_portability_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemCache implements ICachePersistence {
  String? raw;

  @override
  Future<void> deleteSnapshot() async => raw = null;

  @override
  Future<String?> readSnapshot() async => raw;

  @override
  Future<int> snapshotSizeBytes() async => raw?.length ?? 0;

  @override
  Future<void> writeSnapshot(String content) async => raw = content;
}

class _SignedOutAuthController extends AuthController {
  @override
  Future<AuthSessionState> build() async => const AuthSessionState.signedOut();
}

void main() {
  const pubKey =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const workCoordA = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: pubKey,
    identifier: 'lord-of-mysteries',
  );
  const workCoordB = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: pubKey,
    identifier: 'omniscient-reader',
  );
  const chapCoordA = AddressableCoordinate(
    kind: NostrKinds.daoStreamChapter,
    pubkey: pubKey,
    identifier: 'lord-of-mysteries:c12:pt-BR',
  );

  final workA = WorkEntity(
    id: 'w-a',
    coordinate: workCoordA,
    creatorPubKey: pubKey,
    title: 'Lord of the Mysteries',
    updatedAt: DateTime.utc(2027, 1, 1),
  );
  final workB = WorkEntity(
    id: 'w-b',
    coordinate: workCoordB,
    creatorPubKey: pubKey,
    title: 'Omniscient Reader',
    updatedAt: DateTime.utc(2027, 1, 1),
  );

  const service = DaoStreamBackupService();

  DaoStreamBackupEnvelope buildSampleEnvelope() {
    final t = DateTime.utc(2027, 1, 1, 12, 0);
    return service.buildBackup(
      library: LibraryState(
        worksByCategory: {
          ReadingListCategory.reading: [workA],
          ReadingListCategory.favorites: [workA],
        },
        progressByWorkKey: {
          workCoordA.toTagValue(): ReadingProgressEntity(
            workCoordinate: workCoordA,
            lastChapterCoordinate: chapCoordA,
            lastChapterNumber: '12',
            currentPage: 7,
            scrollRatio: 0.45,
            updatedAt: t,
          ),
        },
      ),
      streak: ReadingStreakState(
        activeDays: const {'2026-12-31', '2027-01-01'},
        entries: [
          ReadingHistoryEntry(
            workCoordinate: workCoordA,
            workTitle: workA.title,
            chapterNumberRaw: '12',
            page: 7,
            timestamp: t,
          ),
        ],
      ),
      bookmarks: PageBookmarksState(
        items: [
          PageBookmark(
            id: PageBookmark.buildId(chapCoordA.toTagValue(), 7),
            workCoordinate: workCoordA,
            workTitle: workA.title,
            chapterCoordinate: chapCoordA,
            chapterNumberRaw: '12',
            pageIndex: 7,
            note: 'Cena épica',
            createdAt: t,
          ),
        ],
      ),
      preferences: AppPreferencesData(
        themeModeName: AppThemeMode.amoled.name,
        themeConfig: const DaoThemeConfig(
          mode: AppThemeMode.amoled,
          iconPack: DaoIconPack.arcane,
        ),
        mutedWords: const {'spoiler-final'},
        autoDownloadNewChapters: true,
        autoDeleteReadDownloads: true,
        readerExtra: const ReaderExtraPreferences(
          scaleMode: ReaderScaleMode.fitWidth,
        ),
      ),
      accountPubKey: pubKey,
      appVersion: '0.6.0',
      exportedAt: t,
    );
  }

  group('DaoStreamBackupService', () {
    test('round-trips full backup JSON without leaking private keys (nsec)', () {
      final envelope = buildSampleEnvelope();
      final jsonStr = envelope.toPrettyJson();

      expect(jsonStr, contains('"schema": "daostream.backup.v1"'));
      expect(jsonStr.toLowerCase(), isNot(contains('nsec1')));
      expect(envelope.suggestedFileName, endsWith('.json'));

      final parsed = service.parseAndValidate(jsonStr);
      expect(parsed.summary.uniqueWorksCount, 1);
      expect(parsed.summary.progressCount, 1);
      expect(parsed.summary.historyEntriesCount, 1);
      expect(parsed.summary.streakDaysCount, 2);
      expect(parsed.summary.pageBookmarksCount, 1);
      expect(parsed.summary.mutedWordsCount, 1);
      expect(parsed.preferences?.autoDownloadNewChapters, isTrue);
      expect(parsed.preferences?.autoDeleteReadDownloads, isTrue);
      expect(
        parsed.preferences?.readerExtra.scaleMode,
        ReaderScaleMode.fitWidth,
      );
      expect(
        parsed.library.progressByWorkKey[workCoordA.toTagValue()]?.currentPage,
        7,
      );
    });

    test('rejects invalid JSON, wrong schema and future backup versions', () {
      expect(() => service.parseAndValidate(''), throwsFormatException);
      expect(() => service.parseAndValidate('{not-json'), throwsFormatException);
      expect(
        () => service.parseAndValidate('{"schema":"other.v1"}'),
        throwsFormatException,
      );
      expect(
        () => service.parseAndValidate(
          '{"schema":"daostream.backup.v1","version":99}',
        ),
        throwsFormatException,
      );
    });
  });

  group('Controllers restoreFromBackup (merge vs replace)', () {
    test('merges works, preserves newer progress and replaces cleanly when requested', () async {
      final libCache = _MemCache();
      final streakCache = _MemCache();
      final bmCache = _MemCache();
      final prefsCache = _MemCache();

      final container = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(_SignedOutAuthController.new),
          libraryPersistenceProvider.overrideWithValue(libCache),
          readingHistoryPersistenceProvider.overrideWithValue(streakCache),
          pageBookmarksPersistenceProvider.overrideWithValue(bmCache),
          appPreferencesPersistenceProvider.overrideWithValue(prefsCache),
        ],
      );
      addTearDown(container.dispose);

      // Estado local inicial: obra B + progresso mais novo na obra A + palavra 'local'
      final newerTime = DateTime.utc(2027, 1, 2, 10, 0);
      await container.read(libraryControllerProvider.notifier).restoreFromBackup(
        LibrarySnapshotData(
          worksByCategory: {
            ReadingListCategory.reading: [workA],
            ReadingListCategory.planToRead: [workB],
          },
          progressByWorkKey: {
            workCoordA.toTagValue(): ReadingProgressEntity(
              workCoordinate: workCoordA,
              lastChapterCoordinate: chapCoordA,
              lastChapterNumber: '15',
              currentPage: 20,
              updatedAt: newerTime,
            ),
          },
        ),
        replace: true,
      );
      await container.read(appPreferencesProvider.notifier).addMutedWord('local');

      // Mescla com backup mais antigo -> mantém obra B, mantém progresso mais novo (Cap 15) e une palavras silenciadas
      final backup = buildSampleEnvelope();
      await container.read(libraryControllerProvider.notifier).restoreFromBackup(
        backup.library,
        replace: false,
      );
      await container
          .read(appPreferencesProvider.notifier)
          .restoreFromBackup(backup.preferences!, replace: false);

      final mergedLib = container.read(libraryControllerProvider);
      expect(mergedLib.worksIn(ReadingListCategory.reading).length, 1);
      expect(mergedLib.worksIn(ReadingListCategory.planToRead).length, 1);
      expect(mergedLib.progressFor(workCoordA)?.lastChapterNumber, '15');
      expect(
        container.read(appPreferencesProvider).mutedWords,
        containsAll(['local', 'spoiler-final']),
      );

      // Substituição total -> remove obra B e volta progresso do backup (Cap 12)
      await container.read(libraryControllerProvider.notifier).restoreFromBackup(
        backup.library,
        replace: true,
      );
      final replacedLib = container.read(libraryControllerProvider);
      expect(replacedLib.worksIn(ReadingListCategory.planToRead), isEmpty);
      expect(replacedLib.progressFor(workCoordA)?.lastChapterNumber, '12');
    });
  });

  group('BackupPortabilityCard UI', () {
    testWidgets('pastes JSON backup, shows preview dialog and restores live counts', (tester) async {
      final libCache = _MemCache();
      final streakCache = _MemCache();
      final bmCache = _MemCache();
      final prefsCache = _MemCache();

      final sampleJson = buildSampleEnvelope().toPrettyJson();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_SignedOutAuthController.new),
            libraryPersistenceProvider.overrideWithValue(libCache),
            readingHistoryPersistenceProvider.overrideWithValue(streakCache),
            pageBookmarksPersistenceProvider.overrideWithValue(bmCache),
            appPreferencesPersistenceProvider.overrideWithValue(prefsCache),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: BackupPortabilityCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Backup Completo & Portabilidade (.json)'),
        findsOneWidget,
      );
      expect(find.text('Sem nsec'), findsOneWidget);
      expect(find.text('0 obras'), findsOneWidget);

      // Abre modal de colar JSON
      await tester.tap(find.text('Colar JSON'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('backup_paste_json_field')),
        sampleJson,
      );
      await tester.tap(find.text('Validar backup'));
      await tester.pumpAndSettle();

      // Modal de prévia & confirmação
      expect(find.text('Restaurar Backup do DaoStream'), findsOneWidget);
      expect(find.text('1 obras'), findsOneWidget);
      expect(find.text('1 marcadores'), findsOneWidget);
      expect(find.text('Mesclar'), findsOneWidget);
      expect(find.text('Substituir'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_confirm_restore_btn')));
      await tester.pumpAndSettle();

      // Cartão principal atualizado com os contadores restaurados
      expect(find.text('1 obras'), findsOneWidget);
      expect(find.text('1 no histórico'), findsOneWidget);
      expect(find.text('1 marcadores'), findsOneWidget);
      expect(find.text('1 silenciadas'), findsOneWidget);
    });
  });
}

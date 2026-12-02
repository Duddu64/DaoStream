import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/reading_progress.dart';
import '../../domain/entities/work.dart';
import 'auth_controller.dart';

class LibraryState {
  final Map<ReadingListCategory, List<WorkEntity>> worksByCategory;
  final Map<String, ReadingProgressEntity> progressByWorkKey;

  const LibraryState({
    this.worksByCategory = const {},
    this.progressByWorkKey = const {},
  });

  List<WorkEntity> worksIn(ReadingListCategory category) =>
      worksByCategory[category] ?? const [];

  ReadingListCategory? categoryOf(AddressableCoordinate workCoord) {
    for (final entry in worksByCategory.entries) {
      if (entry.key == ReadingListCategory.favorites) continue;
      if (entry.value.any((w) => w.coordinate == workCoord)) {
        return entry.key;
      }
    }
    return null;
  }

  bool isFavorite(AddressableCoordinate workCoord) =>
      worksIn(ReadingListCategory.favorites)
          .any((w) => w.coordinate == workCoord);

  ReadingProgressEntity? progressFor(AddressableCoordinate workCoord) =>
      progressByWorkKey[workCoord.toTagValue()];
}

class LibraryController extends Notifier<LibraryState> {
  @override
  LibraryState build() => const LibraryState();

  /// Define o status de leitura principal da obra (Lendo / Pretendo ler / Concluído / etc.)
  /// e sincroniza via NIP-51 (`kind: 30003`) caso o usuário esteja autenticado.
  Future<void> setWorkStatusCategory(
    WorkEntity work,
    ReadingListCategory targetCategory,
  ) async {
    final nextMap = <ReadingListCategory, List<WorkEntity>>{
      for (final entry in state.worksByCategory.entries)
        entry.key: List<WorkEntity>.of(entry.value),
    };

    if (targetCategory == ReadingListCategory.favorites) {
      final favs = nextMap.putIfAbsent(
        ReadingListCategory.favorites,
        () => <WorkEntity>[],
      );
      final exists = favs.any((w) => w.coordinate == work.coordinate);
      if (exists) {
        favs.removeWhere((w) => w.coordinate == work.coordinate);
      } else {
        favs.insert(0, work);
      }
    } else {
      for (final cat in ReadingListCategory.values) {
        if (cat == ReadingListCategory.favorites ||
            cat == ReadingListCategory.custom) {
          continue;
        }
        nextMap[cat]?.removeWhere((w) => w.coordinate == work.coordinate);
      }
      final bucket = nextMap.putIfAbsent(targetCategory, () => <WorkEntity>[]);
      bucket.insert(0, work);
    }

    state = LibraryState(
      worksByCategory: Map.unmodifiable(
        nextMap.map((k, v) => MapEntry(k, List.unmodifiable(v))),
      ),
      progressByWorkKey: state.progressByWorkKey,
    );

    await _syncListToRelaysIfSignedIn(targetCategory);
  }

  Future<void> removeWorkFromCategory(
    AddressableCoordinate coord,
    ReadingListCategory category,
  ) async {
    final current = state.worksByCategory[category];
    if (current == null) return;

    final updated = current
        .where((w) => w.coordinate != coord)
        .toList(growable: false);
    final nextMap = Map<ReadingListCategory, List<WorkEntity>>.of(
      state.worksByCategory,
    )..[category] = updated;

    state = LibraryState(
      worksByCategory: Map.unmodifiable(nextMap),
      progressByWorkKey: state.progressByWorkKey,
    );

    await _syncListToRelaysIfSignedIn(category);
  }

  void updateReadingProgress({
    required WorkEntity work,
    required ChapterEntity chapter,
    required int currentPage,
    required double scrollRatio,
    bool markChapterRead = false,
  }) {
    final key = work.coordinate.toTagValue();
    final existing = state.progressByWorkKey[key];
    final readChapters = <String>{
      ...?existing?.readChapters,
      if (markChapterRead) chapter.chapterNumberRaw,
    };

    final updated = ReadingProgressEntity(
      workCoordinate: work.coordinate,
      externalId: work.externalIds.isNotEmpty ? work.externalIds.first : null,
      lastChapterCoordinate: chapter.coordinate,
      lastChapterNumber: chapter.chapterNumberRaw,
      currentPage: currentPage,
      scrollRatio: scrollRatio.clamp(0.0, 1.0),
      readChapters: Set.unmodifiable(readChapters),
      updatedAt: DateTime.now().toUtc(),
    );

    final nextProgress = Map<String, ReadingProgressEntity>.of(
      state.progressByWorkKey,
    )..[key] = updated;

    state = LibraryState(
      worksByCategory: state.worksByCategory,
      progressByWorkKey: Map.unmodifiable(nextProgress),
    );

    _syncProgressToRelaysIfSignedIn(updated);
  }

  void _syncProgressToRelaysIfSignedIn(ReadingProgressEntity progress) {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) return;
    ref
        .read(libraryRepositoryProvider)
        .saveReadingProgress(progress: progress, signer: session.signer!)
        .catchError((_) {});
  }

  Future<void> _syncListToRelaysIfSignedIn(ReadingListCategory category) async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) return;
    if (category == ReadingListCategory.custom) return;

    final works = state.worksIn(category);
    final list = ReadingListEntity(
      id: '',
      coordinate: AddressableCoordinate(
        kind: NostrKinds.bookmarkSet,
        pubkey: session.pubKeyHex!,
        identifier: category.reservedDTag,
      ),
      ownerPubKey: session.pubKeyHex!,
      dTag: category.reservedDTag,
      category: category,
      title: category.defaultTitle,
      workCoordinates: works.map((w) => w.coordinate).toList(growable: false),
      updatedAt: DateTime.now().toUtc(),
    );

    try {
      await ref.read(libraryRepositoryProvider).saveReadingList(
        list: list,
        signer: session.signer!,
      );
    } catch (_) {
      // Estado otimista permanece em memória; reconciliação ocorrerá na próxima sync.
    }
  }
}

final libraryControllerProvider =
    NotifierProvider<LibraryController, LibraryState>(LibraryController.new);

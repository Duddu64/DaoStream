import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/providers/network.dart';
import '../../data/services/device_hardware_service.dart';
import '../../data/services/local_notification_service.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/work.dart';
import '../utils/chapter_grouping.dart';
import 'library_controller.dart';
import 'offline_download_controller.dart';
import 'preferences_controller.dart';

/// Alerta de novo capítulo detectado para uma obra salva na biblioteca do usuário.
class ChapterUpdateAlert {
  final WorkEntity work;
  final ChapterEntity latestChapter;
  final List<ChapterEntity> allChapters;
  final int unreadChaptersCount;
  final bool isSeen;

  const ChapterUpdateAlert({
    required this.work,
    required this.latestChapter,
    required this.allChapters,
    required this.unreadChaptersCount,
    this.isSeen = false,
  });

  String get chapterCoordKey => latestChapter.coordinate.toTagValue();

  ChapterUpdateAlert copyWith({bool? isSeen}) => ChapterUpdateAlert(
    work: work,
    latestChapter: latestChapter,
    allChapters: allChapters,
    unreadChaptersCount: unreadChaptersCount,
    isSeen: isSeen ?? this.isSeen,
  );
}

class ChapterUpdatesState {
  final List<ChapterUpdateAlert> alerts;
  final bool isChecking;
  final DateTime? lastCheckedAt;
  final Set<String> seenChapterCoordKeys;

  const ChapterUpdatesState({
    this.alerts = const <ChapterUpdateAlert>[],
    this.isChecking = false,
    this.lastCheckedAt,
    this.seenChapterCoordKeys = const <String>{},
  });

  int get unseenCount => alerts.where((a) => !a.isSeen).length;

  ChapterUpdateAlert? alertForWork(String workCanonicalKey) {
    for (final alert in alerts) {
      if (alert.work.canonicalKey == workCanonicalKey) return alert;
    }
    return null;
  }

  ChapterUpdatesState copyWith({
    List<ChapterUpdateAlert>? alerts,
    bool? isChecking,
    DateTime? lastCheckedAt,
    Set<String>? seenChapterCoordKeys,
  }) => ChapterUpdatesState(
    alerts: alerts ?? this.alerts,
    isChecking: isChecking ?? this.isChecking,
    lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    seenChapterCoordKeys: seenChapterCoordKeys ?? this.seenChapterCoordKeys,
  );
}

/// Calcula alertas de capítulos novos não lidos para obras monitoradas da biblioteca.
List<ChapterUpdateAlert> computeChapterUpdateAlerts({
  required LibraryState library,
  required List<ChapterEntity> Function(WorkEntity work) chaptersForWork,
  Set<String> seenChapterCoordKeys = const <String>{},
}) {
  final monitoredWorks = <String, WorkEntity>{};
  for (final cat in const [
    ReadingListCategory.reading,
    ReadingListCategory.favorites,
    ReadingListCategory.planToRead,
  ]) {
    for (final work in library.worksIn(cat)) {
      monitoredWorks[work.canonicalKey] = work;
    }
  }

  final alerts = <ChapterUpdateAlert>[];
  for (final work in monitoredWorks.values) {
    final chapters = chaptersForWork(work);
    if (chapters.isEmpty) continue;

    final groups = groupChaptersByNumber(chapters);
    if (groups.isEmpty) continue;

    final progress = library.progressFor(work.coordinate);
    final readSet = progress?.readChapters ?? const <String>{};
    final lastReadNum = progress?.lastChapterNumber != null
        ? double.tryParse(
            progress!.lastChapterNumber!.trim().replaceAll(',', '.'),
          )
        : null;

    final unreadGroups = groups.where((g) {
      if (readSet.contains(g.chapterNumberRaw)) return false;
      if (lastReadNum != null && g.chapterNumber <= lastReadNum) return false;
      return true;
    }).toList(growable: false);

    if (unreadGroups.isEmpty) continue;

    final latestGroup = unreadGroups.last;
    final latestChapter = latestGroup.preferredTranslation();
    final coordKey = latestChapter.coordinate.toTagValue();

    alerts.add(
      ChapterUpdateAlert(
        work: work,
        latestChapter: latestChapter,
        allChapters: chapters,
        unreadChaptersCount: unreadGroups.length,
        isSeen: seenChapterCoordKeys.contains(coordKey),
      ),
    );
  }

  alerts.sort(
    (a, b) => b.latestChapter.publishedAt.compareTo(a.latestChapter.publishedAt),
  );
  return List<ChapterUpdateAlert>.unmodifiable(alerts);
}

/// Controlador reativo de atualizações de capítulos da biblioteca:
/// - Alimenta os **Stories automáticos** de novos capítulos no `FeedScreen`;
/// - Alimenta a categoria **Novos Capítulos** na `NotificationsScreen`;
/// - Dispara notificações locais nativas no Android quando habilitadas.
class ChapterUpdatesController extends Notifier<ChapterUpdatesState> {
  final Set<String> _notifiedCoordKeys = <String>{};

  @override
  ChapterUpdatesState build() {
    final library = ref.watch(libraryControllerProvider);
    final store = ref.watch(localEventStoreProvider);
    final initialAlerts = computeChapterUpdateAlerts(
      library: library,
      chaptersForWork: (work) => store.getChaptersForWork(work.coordinate),
    );
    return ChapterUpdatesState(alerts: initialAlerts);
  }

  /// Recalcula imediatamente os alertas a partir do cache local (sem rede).
  void scanLocalStore() {
    final library = ref.read(libraryControllerProvider);
    final store = ref.read(localEventStoreProvider);
    final alerts = computeChapterUpdateAlerts(
      library: library,
      chaptersForWork: (work) => store.getChaptersForWork(work.coordinate),
      seenChapterCoordKeys: state.seenChapterCoordKeys,
    );
    state = state.copyWith(alerts: alerts);
  }

  /// Consulta os relays por capítulos `kind: 35002` recentes das obras da
  /// biblioteca, atualiza o cache local e envia notificação local Android para
  /// novos lançamentos ainda não notificados.
  Future<int> checkForNewChapters({bool notify = true}) async {
    if (state.isChecking) return 0;
    final library = ref.read(libraryControllerProvider);
    final monitoredCoords = <String>{};
    for (final cat in const [
      ReadingListCategory.reading,
      ReadingListCategory.favorites,
      ReadingListCategory.planToRead,
    ]) {
      for (final work in library.worksIn(cat)) {
        monitoredCoords.add(work.coordinate.toTagValue());
      }
    }

    if (monitoredCoords.isEmpty) {
      state = state.copyWith(lastCheckedAt: DateTime.now().toUtc());
      return 0;
    }

    state = state.copyWith(isChecking: true);
    try {
      final dataSource = ref.read(nostrDataSourceProvider);
      final store = ref.read(localEventStoreProvider);
      try {
        await dataSource.initRelays();
        final filter = NostrFilter(
          kinds: const [NostrKinds.daoStreamChapter],
          additionalFilters: <String, dynamic>{
            '#a': monitoredCoords.toList(growable: false),
          },
          limit: 120,
        );
        await dataSource
            .subscribeFilters([filter])
            .take(80)
            .timeout(
              const Duration(seconds: 4),
              onTimeout: (sink) => sink.close(),
            )
            .forEach(store.upsertEvent);
      } catch (e) {
        ref.read(appLoggerProvider).warning(
          'ChapterUpdates',
          'Falha ao consultar relays para novos capítulos (usando cache local)',
          error: e,
        );
      }

      final alerts = computeChapterUpdateAlerts(
        library: library,
        chaptersForWork: (work) => store.getChaptersForWork(work.coordinate),
        seenChapterCoordKeys: state.seenChapterCoordKeys,
      );
      state = state.copyWith(
        alerts: alerts,
        isChecking: false,
        lastCheckedAt: DateTime.now().toUtc(),
      );

      var notified = 0;
      final prefs = ref.read(appPreferencesProvider);
      final allowNotify = notify && prefs.chapterNotificationsEnabled;
      if (allowNotify) {
        final notifService = ref.read(localNotificationServiceProvider);
        for (final alert in alerts) {
          if (alert.isSeen || _notifiedCoordKeys.contains(alert.chapterCoordKey)) {
            continue;
          }
          _notifiedCoordKeys.add(alert.chapterCoordKey);
          final ok = await notifService.showChapterUpdateNotification(
            id: alert.work.canonicalKey.hashCode & 0x7fffffff,
            title: '${alert.work.title} — Cap. ${alert.latestChapter.chapterNumberRaw}',
            body: alert.unreadChaptersCount > 1
                ? '${alert.unreadChaptersCount} capítulos novos disponíveis para ler.'
                : 'Novo capítulo disponível no DaoStream.',
            workCoordinate: alert.work.coordinate.toTagValue(),
          );
          if (ok) notified++;
        }
      }

      // Automação estilo Mihon: baixa automaticamente novos capítulos de obras
      // em "Lendo" ou "Favoritos" respeitando a preferência "Apenas no Wi-Fi".
      if (prefs.autoDownloadNewChapters && alerts.isNotEmpty) {
        final canDownload =
            !prefs.autoDownloadWifiOnly ||
            await ref.read(deviceHardwareServiceProvider).checkIsOnWifi();
        if (canDownload) {
          final downloadState = ref.read(offlineDownloadControllerProvider);
          final downloadCtrl = ref.read(
            offlineDownloadControllerProvider.notifier,
          );
          for (final alert in alerts) {
            final isReadingOrFav =
                library.categoryOf(alert.work.coordinate) ==
                    ReadingListCategory.reading ||
                library.isFavorite(alert.work.coordinate);
            if (!isReadingOrFav) continue;
            final chapterKey = alert.latestChapter.coordinate.toTagValue();
            if (downloadState.isDownloaded(chapterKey) ||
                downloadState.jobFor(chapterKey)?.isActive == true) {
              continue;
            }
            unawaited(
              downloadCtrl.enqueueChapter(
                work: alert.work,
                chapter: alert.latestChapter,
              ),
            );
          }
        }
      }
      return notified;
    } finally {
      if (state.isChecking) {
        state = state.copyWith(isChecking: false);
      }
    }
  }

  void markChapterSeen(String chapterCoordKey) {
    final nextSeen = <String>{...state.seenChapterCoordKeys, chapterCoordKey};
    state = state.copyWith(
      seenChapterCoordKeys: Set<String>.unmodifiable(nextSeen),
      alerts: state.alerts
          .map(
            (a) => a.chapterCoordKey == chapterCoordKey
                ? a.copyWith(isSeen: true)
                : a,
          )
          .toList(growable: false),
    );
  }

  void markAllSeen() {
    final nextSeen = <String>{
      ...state.seenChapterCoordKeys,
      ...state.alerts.map((a) => a.chapterCoordKey),
    };
    state = state.copyWith(
      seenChapterCoordKeys: Set<String>.unmodifiable(nextSeen),
      alerts: state.alerts
          .map((a) => a.copyWith(isSeen: true))
          .toList(growable: false),
    );
  }
}

final chapterUpdatesControllerProvider =
    NotifierProvider<ChapterUpdatesController, ChapterUpdatesState>(
      ChapterUpdatesController.new,
    );

import 'dart:async';
import 'dart:collection';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/providers/network.dart';
import '../../data/services/chapter_page_resolver.dart';
import '../../data/services/offline_chapter_storage.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import 'preferences_controller.dart';

final offlineChapterStorageProvider = Provider<IOfflineChapterStorage>(
  (ref) => createDefaultOfflineChapterStorage(),
);

final offlineDownloadHttpClientProvider = Provider<http.Client>(
  (ref) => http.Client(),
);

/// Pausa gentil entre páginas baixadas para evitar rate-limit (ex.: MangaDex At-Home).
final offlineDownloadPageDelayProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 250),
);

/// Atraso base de backoff exponencial em HTTP 429 / 503 durante downloads offline.
final offlineDownloadRetryDelayProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 800),
);

enum OfflineDownloadStatus { queued, resolving, downloading, failed }

class OfflineDownloadJob {
  final String chapterKey;
  final WorkEntity work;
  final ChapterEntity chapter;
  final OfflineDownloadStatus status;
  final int completedPages;
  final int totalPages;
  final String? errorMessage;

  const OfflineDownloadJob({
    required this.chapterKey,
    required this.work,
    required this.chapter,
    this.status = OfflineDownloadStatus.queued,
    this.completedPages = 0,
    this.totalPages = 0,
    this.errorMessage,
  });

  double? get progress =>
      totalPages > 0 ? (completedPages / totalPages).clamp(0.0, 1.0) : null;

  bool get isActive =>
      status == OfflineDownloadStatus.queued ||
      status == OfflineDownloadStatus.resolving ||
      status == OfflineDownloadStatus.downloading;

  OfflineDownloadJob copyWith({
    OfflineDownloadStatus? status,
    int? completedPages,
    int? totalPages,
    String? errorMessage,
    bool clearError = false,
  }) {
    return OfflineDownloadJob(
      chapterKey: chapterKey,
      work: work,
      chapter: chapter,
      status: status ?? this.status,
      completedPages: completedPages ?? this.completedPages,
      totalPages: totalPages ?? this.totalPages,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class OfflineDownloadsState {
  final Map<String, DownloadedChapterRecord> downloadedByKey;
  final Map<String, OfflineDownloadJob> jobsByKey;
  final bool isHydrated;

  const OfflineDownloadsState({
    this.downloadedByKey = const {},
    this.jobsByKey = const {},
    this.isHydrated = false,
  });

  bool isDownloaded(String chapterKey) =>
      downloadedByKey.containsKey(chapterKey);

  DownloadedChapterRecord? recordFor(String chapterKey) =>
      downloadedByKey[chapterKey];

  OfflineDownloadJob? jobFor(String chapterKey) => jobsByKey[chapterKey];

  int get totalDownloadedChapters => downloadedByKey.length;

  int get totalDownloadedBytes => downloadedByKey.values.fold<int>(
    0,
    (sum, r) => sum + r.totalBytes,
  );

  int get activeJobsCount => jobsByKey.values.where((j) => j.isActive).length;

  List<DownloadedChapterRecord> recordsForWork(String workKey) {
    final list = downloadedByKey.values
        .where((r) => r.workKey == workKey)
        .toList()
      ..sort((a, b) => a.chapterNumber.compareTo(b.chapterNumber));
    return List<DownloadedChapterRecord>.unmodifiable(list);
  }

  OfflineDownloadsState copyWith({
    Map<String, DownloadedChapterRecord>? downloadedByKey,
    Map<String, OfflineDownloadJob>? jobsByKey,
    bool? isHydrated,
  }) {
    return OfflineDownloadsState(
      downloadedByKey: downloadedByKey ?? this.downloadedByKey,
      jobsByKey: jobsByKey ?? this.jobsByKey,
      isHydrated: isHydrated ?? this.isHydrated,
    );
  }
}

/// Controlador da fila de downloads offline de capítulos.
///
/// Resolve páginas via [chapterPageResolverProvider] (NOSTR/Blossom `imeta` ou
/// MangaDex At-Home), baixa cada imagem com fallback de mirrors e salva em
/// disco para leitura instantânea sem internet no `ReaderScreen`.
class OfflineDownloadController extends Notifier<OfflineDownloadsState> {
  final Queue<String> _queue = Queue<String>();
  final Set<String> _cancelledKeys = <String>{};
  bool _processing = false;
  bool _hydrated = false;
  bool _disposed = false;

  @override
  OfflineDownloadsState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _queue.clear();
    });
    return const OfflineDownloadsState();
  }

  Future<void> hydrate() async {
    if (_hydrated) return;
    _hydrated = true;
    final storage = ref.read(offlineChapterStorageProvider);
    if (!storage.isSupported) {
      if (!_disposed) state = state.copyWith(isHydrated: true);
      return;
    }
    final records = await storage.loadIndex();
    if (_disposed) return;
    state = state.copyWith(
      downloadedByKey: Map<String, DownloadedChapterRecord>.unmodifiable(
        records,
      ),
      isHydrated: true,
    );
  }

  /// Retorna as páginas locais prontas para o `ReaderScreen` caso o capítulo
  /// já esteja baixado e os arquivos existam.
  List<MediaAsset>? offlineMediaAssetsFor(String chapterKey) {
    final record = state.downloadedByKey[chapterKey];
    if (record == null || record.pageFilePaths.isEmpty) return null;
    return record.toOfflineMediaAssets();
  }

  Future<void> enqueueChapter({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) async {
    final storage = ref.read(offlineChapterStorageProvider);
    if (!storage.isSupported) return;

    final key = chapter.coordinate.toTagValue();
    if (state.isDownloaded(key)) return;
    final existing = state.jobsByKey[key];
    if (existing != null && existing.isActive) return;

    _cancelledKeys.remove(key);
    final job = OfflineDownloadJob(
      chapterKey: key,
      work: work,
      chapter: chapter,
      status: OfflineDownloadStatus.queued,
    );

    final nextJobs = Map<String, OfflineDownloadJob>.from(state.jobsByKey)
      ..[key] = job;
    state = state.copyWith(jobsByKey: Map.unmodifiable(nextJobs));
    _queue.add(key);
    unawaited(_drainQueue());
  }

  Future<int> enqueueBatch({
    required WorkEntity work,
    required List<ChapterEntity> chapters,
  }) async {
    final storage = ref.read(offlineChapterStorageProvider);
    if (!storage.isSupported) return 0;

    var added = 0;
    final nextJobs = Map<String, OfflineDownloadJob>.from(state.jobsByKey);
    for (final ch in chapters) {
      final key = ch.coordinate.toTagValue();
      if (state.isDownloaded(key)) continue;
      final existing = nextJobs[key];
      if (existing != null && existing.isActive) continue;

      _cancelledKeys.remove(key);
      nextJobs[key] = OfflineDownloadJob(
        chapterKey: key,
        work: work,
        chapter: ch,
        status: OfflineDownloadStatus.queued,
      );
      _queue.add(key);
      added++;
    }
    if (added > 0) {
      state = state.copyWith(jobsByKey: Map.unmodifiable(nextJobs));
      unawaited(_drainQueue());
    }
    return added;
  }

  Future<void> cancelDownload(String chapterKey) async {
    _cancelledKeys.add(chapterKey);
    _queue.remove(chapterKey);
    final nextJobs = Map<String, OfflineDownloadJob>.from(state.jobsByKey)
      ..remove(chapterKey);
    state = state.copyWith(jobsByKey: Map.unmodifiable(nextJobs));
    await ref.read(offlineChapterStorageProvider).deleteChapterFolder(chapterKey);
  }

  Future<void> deleteDownloadedChapter(String chapterKey) async {
    final storage = ref.read(offlineChapterStorageProvider);
    await storage.deleteChapterFolder(chapterKey);
    final nextDownloaded = Map<String, DownloadedChapterRecord>.from(
      state.downloadedByKey,
    )..remove(chapterKey);
    state = state.copyWith(
      downloadedByKey: Map.unmodifiable(nextDownloaded),
    );
    await storage.saveIndex(nextDownloaded);
  }

  Future<void> clearAllDownloads() async {
    for (final key in state.jobsByKey.keys) {
      _cancelledKeys.add(key);
    }
    _queue.clear();
    final storage = ref.read(offlineChapterStorageProvider);
    await storage.clearAll();
    state = state.copyWith(
      downloadedByKey: const {},
      jobsByKey: const {},
    );
  }

  Future<void> _drainQueue() async {
    if (_processing) return;
    _processing = true;
    try {
      while (_queue.isNotEmpty && !_disposed) {
        final key = _queue.removeFirst();
        if (_cancelledKeys.remove(key)) continue;
        final job = state.jobsByKey[key];
        if (job == null) continue;
        await _processJob(job);
      }
    } finally {
      _processing = false;
    }
  }

  Future<void> _processJob(OfflineDownloadJob job) async {
    final key = job.chapterKey;
    final storage = ref.read(offlineChapterStorageProvider);
    final resolver = ref.read(chapterPageResolverProvider);
    final blossom = ref.read(blossomClientProvider);
    final config = ref.read(appConfigProvider);
    final dataSaver = ref.read(appPreferencesProvider).readerExtra.dataSaver;
    final httpClient = ref.read(offlineDownloadHttpClientProvider);

    _updateJob(key, (j) => j.copyWith(status: OfflineDownloadStatus.resolving));

    try {
      final resolved = await resolver.resolve(
        work: job.work,
        chapter: job.chapter,
        dataSaver: dataSaver,
      );
      if (_disposed || _cancelledKeys.contains(key)) {
        await storage.deleteChapterFolder(key);
        return;
      }

      if (!resolved.hasPages) {
        _updateJob(
          key,
          (j) => j.copyWith(
            status: OfflineDownloadStatus.failed,
            errorMessage:
                resolved.errorMessage ??
                'Este capítulo só está disponível em link externo e não possui páginas para download.',
          ),
        );
        return;
      }

      final pages = resolved.pages;
      _updateJob(
        key,
        (j) => j.copyWith(
          status: OfflineDownloadStatus.downloading,
          completedPages: 0,
          totalPages: pages.length,
          clearError: true,
        ),
      );

      final savedPaths = <String>[];
      var totalBytes = 0;

      for (var i = 0; i < pages.length; i++) {
        if (_disposed || _cancelledKeys.contains(key)) {
          await storage.deleteChapterFolder(key);
          return;
        }

        final candidates = blossom.resolveCandidateUrls(
          pages[i],
          extraBlossomServers: config.blossomServers,
        );
        final bytes = await _downloadFirstValidImage(httpClient, candidates);
        if (bytes == null || bytes.isEmpty) {
          throw Exception('Falha ao baixar página ${i + 1} de ${pages.length}.');
        }

        final path = await storage.writePageBytes(
          chapterKey: key,
          pageIndex: i + 1,
          bytes: bytes,
        );
        savedPaths.add(path);
        totalBytes += bytes.length;

        if (!_disposed && !_cancelledKeys.contains(key)) {
          _updateJob(key, (j) => j.copyWith(completedPages: i + 1));
        }

        final pageDelay = ref.read(offlineDownloadPageDelayProvider);
        if (pageDelay > Duration.zero && i + 1 < pages.length) {
          await Future<void>.delayed(pageDelay);
        }
      }

      if (_disposed || _cancelledKeys.contains(key)) {
        await storage.deleteChapterFolder(key);
        return;
      }

      final record = DownloadedChapterRecord(
        chapterKey: key,
        workKey: job.work.coordinate.toTagValue(),
        workTitle: job.work.title,
        workCoverUrl: job.work.coverUrl,
        readingDirectionName: job.work.readingDirection.name,
        chapterId: job.chapter.id,
        chapterNumberRaw: job.chapter.chapterNumberRaw,
        chapterNumber: job.chapter.chapterNumber,
        chapterTitle: job.chapter.title,
        language: job.chapter.language,
        pageFilePaths: List<String>.unmodifiable(savedPaths),
        totalBytes: totalBytes,
        downloadedAt: DateTime.now().toUtc(),
      );

      final nextDownloaded = Map<String, DownloadedChapterRecord>.from(
        state.downloadedByKey,
      )..[key] = record;
      final nextJobs = Map<String, OfflineDownloadJob>.from(state.jobsByKey)
        ..remove(key);

      await storage.saveIndex(nextDownloaded);
      if (_disposed || _cancelledKeys.contains(key)) return;

      state = state.copyWith(
        downloadedByKey: Map.unmodifiable(nextDownloaded),
        jobsByKey: Map.unmodifiable(nextJobs),
      );
    } catch (e) {
      await storage.deleteChapterFolder(key);
      if (!_disposed && !_cancelledKeys.contains(key)) {
        _updateJob(
          key,
          (j) => j.copyWith(
            status: OfflineDownloadStatus.failed,
            errorMessage: '$e',
          ),
        );
      }
    }
  }

  Future<List<int>?> _downloadFirstValidImage(
    http.Client client,
    List<String> candidates,
  ) async {
    final logger = ref.read(appLoggerProvider);
    final baseBackoff = ref.read(offlineDownloadRetryDelayProvider);

    for (final rawUrl in candidates) {
      final uri = Uri.tryParse(rawUrl);
      if (uri == null || uri.scheme != 'https') continue;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final res = await client
              .get(uri, headers: const {'User-Agent': 'DaoStream/Offline'})
              .timeout(const Duration(seconds: 20));
          if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
            return res.bodyBytes;
          }
          if ((res.statusCode == 429 || res.statusCode == 503) && attempt < 2) {
            final retrySec = int.tryParse(res.headers['retry-after'] ?? '');
            final delay = retrySec != null && retrySec > 0
                ? Duration(seconds: retrySec.clamp(1, 15))
                : baseBackoff * (1 << attempt);
            logger.warning(
              'OfflineDownload',
              'HTTP ${res.statusCode} em ${uri.host}; backoff ${delay.inMilliseconds}ms',
            );
            if (delay > Duration.zero) {
              await Future<void>.delayed(delay);
            }
            continue;
          }
          break;
        } catch (e) {
          logger.warning(
            'OfflineDownload',
            'Erro ao baixar página (${uri.host}, tentativa ${attempt + 1}): $e',
          );
          if (attempt < 2 && baseBackoff > Duration.zero) {
            await Future<void>.delayed(baseBackoff * (1 << attempt));
          }
        }
      }
    }
    return null;
  }

  void _updateJob(
    String chapterKey,
    OfflineDownloadJob Function(OfflineDownloadJob) updater,
  ) {
    final current = state.jobsByKey[chapterKey];
    if (current == null || _disposed) return;
    final nextJobs = Map<String, OfflineDownloadJob>.from(state.jobsByKey)
      ..[chapterKey] = updater(current);
    state = state.copyWith(jobsByKey: Map.unmodifiable(nextJobs));
  }
}

final offlineDownloadControllerProvider =
    NotifierProvider<OfflineDownloadController, OfflineDownloadsState>(
      OfflineDownloadController.new,
    );

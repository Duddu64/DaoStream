import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';

/// Metadados persistidos de um capítulo baixado para leitura 100% offline.
class DownloadedChapterRecord {
  final String chapterKey;
  final String workKey;
  final String workTitle;
  final String workCoverUrl;
  final String readingDirectionName;
  final String chapterId;
  final String chapterNumberRaw;
  final double chapterNumber;
  final String chapterTitle;
  final String language;
  final List<String> pageFilePaths;
  final int totalBytes;
  final DateTime downloadedAt;

  const DownloadedChapterRecord({
    required this.chapterKey,
    required this.workKey,
    required this.workTitle,
    required this.workCoverUrl,
    required this.readingDirectionName,
    required this.chapterId,
    required this.chapterNumberRaw,
    required this.chapterNumber,
    required this.chapterTitle,
    required this.language,
    required this.pageFilePaths,
    required this.totalBytes,
    required this.downloadedAt,
  });

  int get pageCount => pageFilePaths.length;

  List<MediaAsset> toOfflineMediaAssets() => pageFilePaths
      .map(
        (path) => MediaAsset(
          url: 'file://$path',
          localFilePath: path,
        ),
      )
      .toList(growable: false);

  WorkEntity toOfflineWorkEntity() {
    final coord =
        AddressableCoordinate.tryParse(workKey) ??
        AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: '0' * 64,
          identifier: workKey,
        );
    final dir = switch (readingDirectionName) {
      'rtl' => ReadingDirection.rtl,
      'ltr' => ReadingDirection.ltr,
      _ => ReadingDirection.vertical,
    };
    return WorkEntity(
      id: coord.identifier,
      coordinate: coord,
      creatorPubKey: coord.pubkey,
      title: workTitle,
      readingDirection: dir,
      cover: workCoverUrl.isNotEmpty ? MediaAsset(url: workCoverUrl) : null,
      updatedAt: downloadedAt,
    );
  }

  ChapterEntity toOfflineChapterEntity() {
    final coord =
        AddressableCoordinate.tryParse(chapterKey) ??
        AddressableCoordinate(
          kind: NostrKinds.daoStreamChapter,
          pubkey: '0' * 64,
          identifier: chapterId,
        );
    final workCoord =
        AddressableCoordinate.tryParse(workKey) ??
        AddressableCoordinate(
          kind: NostrKinds.daoStreamWork,
          pubkey: coord.pubkey,
          identifier: workKey,
        );
    return ChapterEntity(
      id: chapterId,
      coordinate: coord,
      workCoordinate: workCoord,
      publisherPubKey: coord.pubkey,
      chapterNumberRaw: chapterNumberRaw,
      chapterNumber: chapterNumber,
      title: chapterTitle,
      language: language,
      pages: toOfflineMediaAssets(),
      publishedAt: downloadedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chapterKey': chapterKey,
    'workKey': workKey,
    'workTitle': workTitle,
    'workCoverUrl': workCoverUrl,
    'readingDirectionName': readingDirectionName,
    'chapterId': chapterId,
    'chapterNumberRaw': chapterNumberRaw,
    'chapterNumber': chapterNumber,
    'chapterTitle': chapterTitle,
    'language': language,
    'pageFilePaths': pageFilePaths,
    'totalBytes': totalBytes,
    'downloadedAt': downloadedAt.toUtc().toIso8601String(),
  };

  static DownloadedChapterRecord? tryFromJson(Map<String, dynamic> json) {
    final chapterKey = json['chapterKey'];
    final workKey = json['workKey'];
    final rawPages = json['pageFilePaths'];
    if (chapterKey is! String || workKey is! String || rawPages is! List) {
      return null;
    }
    final pages = rawPages
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (pages.isEmpty) return null;

    return DownloadedChapterRecord(
      chapterKey: chapterKey,
      workKey: workKey,
      workTitle: (json['workTitle'] as String?) ?? workKey,
      workCoverUrl: (json['workCoverUrl'] as String?) ?? '',
      readingDirectionName: (json['readingDirectionName'] as String?) ?? 'vertical',
      chapterId: (json['chapterId'] as String?) ?? chapterKey,
      chapterNumberRaw: (json['chapterNumberRaw'] as String?) ?? '0',
      chapterNumber: (json['chapterNumber'] as num?)?.toDouble() ?? 0.0,
      chapterTitle: (json['chapterTitle'] as String?) ?? 'Capítulo',
      language: (json['language'] as String?) ?? 'pt-BR',
      pageFilePaths: List<String>.unmodifiable(pages),
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      downloadedAt:
          DateTime.tryParse((json['downloadedAt'] as String?) ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}

/// Contrato de armazenamento local de capítulos offline (implementado em disco
/// no Android/Desktop e stub no Web).
abstract class IOfflineChapterStorage {
  bool get isSupported;

  Future<Map<String, DownloadedChapterRecord>> loadIndex();

  Future<void> saveIndex(Map<String, DownloadedChapterRecord> records);

  Future<String> writePageBytes({
    required String chapterKey,
    required int pageIndex,
    required List<int> bytes,
  });

  Future<bool> allFilesExist(List<String> paths);

  Future<void> deleteChapterFolder(String chapterKey);

  Future<void> clearAll();
}

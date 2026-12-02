import '../../core/nostr/nostr_parsers.dart';
import 'work.dart';

/// Progresso de leitura sincronizável via NIP-78 (`kind: 30078`).
class ReadingProgressEntity {
  final AddressableCoordinate workCoordinate;
  final ExternalId? externalId;
  final AddressableCoordinate? lastChapterCoordinate;
  final String? lastChapterNumber;
  final int currentPage;
  final double scrollRatio; // 0.0..1.0
  final Set<String> readChapters;
  final DateTime updatedAt;

  const ReadingProgressEntity({
    required this.workCoordinate,
    this.externalId,
    this.lastChapterCoordinate,
    this.lastChapterNumber,
    this.currentPage = 0,
    this.scrollRatio = 0.0,
    this.readChapters = const {},
    required this.updatedAt,
  });

  Map<String, dynamic> toPayloadJson() => <String, dynamic>{
    'v': 1,
    'work': workCoordinate.toTagValue(),
    if (externalId != null) 'externalId': externalId!.toTagValue(),
    if (lastChapterCoordinate != null)
      'lastChapter': lastChapterCoordinate!.toTagValue(),
    if (lastChapterNumber != null) 'chapterNum': lastChapterNumber,
    'page': currentPage,
    'scrollRatio': scrollRatio.clamp(0.0, 1.0),
    'readChapters': readChapters.toList(growable: false),
    'updatedAt': updatedAt.toUtc().millisecondsSinceEpoch ~/ 1000,
  };

  static ReadingProgressEntity? tryFromPayloadJson(Map<String, dynamic> json) {
    final workRaw = json['work'];
    if (workRaw is! String) return null;
    final workCoord = AddressableCoordinate.tryParse(workRaw);
    if (workCoord == null) return null;

    final lastChapterRaw = json['lastChapter'];
    final lastChapterCoord = lastChapterRaw is String
        ? AddressableCoordinate.tryParse(lastChapterRaw)
        : null;

    final externalRaw = json['externalId'];
    final externalId = externalRaw is String
        ? ExternalId.tryParse(externalRaw)
        : null;

    final page = json['page'] is num ? (json['page'] as num).toInt() : 0;
    final scroll = json['scrollRatio'] is num
        ? (json['scrollRatio'] as num).toDouble().clamp(0.0, 1.0)
        : 0.0;

    final readList = json['readChapters'] is List
        ? (json['readChapters'] as List).whereType<String>().toSet()
        : <String>{};

    final updatedSec = json['updatedAt'] is num
        ? (json['updatedAt'] as num).toInt()
        : 0;

    return ReadingProgressEntity(
      workCoordinate: workCoord,
      externalId: externalId,
      lastChapterCoordinate: lastChapterCoord,
      lastChapterNumber: json['chapterNum'] is String
          ? json['chapterNum'] as String
          : null,
      currentPage: page < 0 ? 0 : page,
      scrollRatio: scroll,
      readChapters: Set.unmodifiable(readList),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        updatedSec * 1000,
        isUtc: true,
      ),
    );
  }
}

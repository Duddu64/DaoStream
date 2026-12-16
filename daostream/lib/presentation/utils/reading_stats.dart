import '../../core/nostr/nostr_kinds.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/work.dart';
import '../controllers/library_controller.dart';

class GenreCount {
  final String name;
  final int count;

  const GenreCount({required this.name, required this.count});
}

/// Estatísticas agregadas de leitura calculadas a partir da biblioteca local/NOSTR.
class ReadingStats {
  final int totalUniqueWorks;
  final int readingCount;
  final int completedCount;
  final int planToReadCount;
  final int onHoldCount;
  final int droppedCount;
  final int favoritesCount;
  final int totalChaptersRead;
  final List<GenreCount> topGenres;

  const ReadingStats({
    required this.totalUniqueWorks,
    required this.readingCount,
    required this.completedCount,
    required this.planToReadCount,
    required this.onHoldCount,
    required this.droppedCount,
    required this.favoritesCount,
    required this.totalChaptersRead,
    required this.topGenres,
  });

  bool get isEmpty => totalUniqueWorks == 0 && totalChaptersRead == 0;

  double get completionRatio =>
      totalUniqueWorks == 0 ? 0.0 : completedCount / totalUniqueWorks;

  factory ReadingStats.fromLibrary(LibraryState library) {
    final uniqueByCoord = <String, WorkEntity>{};
    for (final works in library.worksByCategory.values) {
      for (final w in works) {
        uniqueByCoord[w.coordinate.toTagValue()] = w;
      }
    }

    var totalChapters = 0;
    for (final progress in library.progressByWorkKey.values) {
      totalChapters += progress.readChapters.length;
    }

    final genreCounts = <String, int>{};
    for (final work in uniqueByCoord.values) {
      for (final genre in work.genres) {
        final name = genre.name.trim();
        if (name.isEmpty) continue;
        genreCounts[name] = (genreCounts[name] ?? 0) + 1;
      }
    }

    final sortedGenres =
        genreCounts.entries
            .map((e) => GenreCount(name: e.key, count: e.value))
            .toList(growable: false)
          ..sort((a, b) {
            final cmp = b.count.compareTo(a.count);
            return cmp != 0 ? cmp : a.name.compareTo(b.name);
          });

    return ReadingStats(
      totalUniqueWorks: uniqueByCoord.length,
      readingCount: library.worksIn(ReadingListCategory.reading).length,
      completedCount: library.worksIn(ReadingListCategory.completed).length,
      planToReadCount: library.worksIn(ReadingListCategory.planToRead).length,
      onHoldCount: library.worksIn(ReadingListCategory.onHold).length,
      droppedCount: library.worksIn(ReadingListCategory.dropped).length,
      favoritesCount: library.worksIn(ReadingListCategory.favorites).length,
      totalChaptersRead: totalChapters,
      topGenres: List<GenreCount>.unmodifiable(sortedGenres.take(5)),
    );
  }
}

/// Gera texto editorial compartilhável de uma lista pública NIP-51 (`kind: 30003`)
/// pronto para colar em qualquer cliente NOSTR ou publicar direto no Feed.
String buildShareableReadingListText({
  required ReadingListCategory category,
  required List<WorkEntity> works,
  String? ownerPubKeyHex,
  int maxItems = 15,
}) {
  final buf = StringBuffer()
    ..writeln('📚 Minha lista "${category.defaultTitle}" no #DaoStream (${works.length} obra(s)):');

  for (var i = 0; i < works.length && i < maxItems; i++) {
    final w = works[i];
    buf.writeln('${i + 1}. ${w.title} (${w.workType.name.toUpperCase()})');
  }

  if (works.length > maxItems) {
    buf.writeln('... e mais ${works.length - maxItems} obra(s).');
  }

  if (ownerPubKeyHex != null && ownerPubKeyHex.trim().isNotEmpty) {
    final coord =
        '${NostrKinds.bookmarkSet}:${ownerPubKeyHex.trim().toLowerCase()}:${category.reservedDTag}';
    buf
      ..writeln('')
      ..writeln('NIP-51: $coord');
  }

  buf.write('#manga #manhwa #daostream');
  return buf.toString();
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../data/datasources/cache_persistence.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';

final readingHistoryPersistenceProvider = Provider<ICachePersistence>(
  (ref) => createDefaultCachePersistence(
    fileName: 'daostream_reading_history_v1.json',
  ),
);

/// Formata um [DateTime] local como chave diária `YYYY-MM-DD`.
String formatReadingDayKey(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime? _parseReadingDayKey(String key) {
  final parts = key.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

class ReadingHistoryEntry {
  final AddressableCoordinate workCoordinate;
  final String workTitle;
  final String coverUrl;
  final String chapterNumberRaw;
  final int page;
  final DateTime timestamp;

  const ReadingHistoryEntry({
    required this.workCoordinate,
    required this.workTitle,
    this.coverUrl = '',
    required this.chapterNumberRaw,
    this.page = 0,
    required this.timestamp,
  });

  String get dedupeKey => '${workCoordinate.toTagValue()}::$chapterNumberRaw';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'work': workCoordinate.toTagValue(),
    'title': workTitle,
    'coverUrl': coverUrl,
    'chapter': chapterNumberRaw,
    'page': page,
    'ts': timestamp.toUtc().millisecondsSinceEpoch,
  };

  static ReadingHistoryEntry? tryFromJson(Map<String, dynamic> json) {
    final workRaw = json['work'];
    if (workRaw is! String) return null;
    final coord = AddressableCoordinate.tryParse(workRaw);
    if (coord == null) return null;
    final title = (json['title'] as String?)?.trim() ?? coord.identifier;
    final cover = (json['coverUrl'] as String?)?.trim() ?? '';
    final chapter = (json['chapter'] as String?)?.trim() ?? '?';
    final page = json['page'] is num ? (json['page'] as num).toInt() : 0;
    final ts = json['ts'] is num ? (json['ts'] as num).toInt() : 0;
    return ReadingHistoryEntry(
      workCoordinate: coord,
      workTitle: title.isEmpty ? coord.identifier : title,
      coverUrl: cover,
      chapterNumberRaw: chapter,
      page: page < 0 ? 0 : page,
      timestamp: DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true),
    );
  }
}

class ReadingStreakState {
  final Set<String> activeDays; // YYYY-MM-DD (local)
  final List<ReadingHistoryEntry> entries;
  final bool isHydrated;

  const ReadingStreakState({
    this.activeDays = const <String>{},
    this.entries = const <ReadingHistoryEntry>[],
    this.isHydrated = false,
  });

  bool readToday({DateTime? now}) {
    final todayKey = formatReadingDayKey(now ?? DateTime.now());
    return activeDays.contains(todayKey);
  }

  /// Dias consecutivos lendo até hoje (ou ontem, para não zerar antes do fim do dia).
  int currentStreakDays({DateTime? now}) {
    if (activeDays.isEmpty) return 0;
    final ref = (now ?? DateTime.now()).toLocal();
    var cursor = DateTime(ref.year, ref.month, ref.day);
    if (!activeDays.contains(formatReadingDayKey(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
      if (!activeDays.contains(formatReadingDayKey(cursor))) {
        return 0;
      }
    }
    var streak = 0;
    while (activeDays.contains(formatReadingDayKey(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  /// Maior sequência histórica de dias seguidos lendo.
  int longestStreakDays() {
    if (activeDays.isEmpty) return 0;
    final dates = activeDays
        .map(_parseReadingDayKey)
        .whereType<DateTime>()
        .toList(growable: false)
      ..sort();
    if (dates.isEmpty) return 0;

    var best = 1;
    var current = 1;
    for (var i = 1; i < dates.length; i++) {
      final diffDays = dates[i].difference(dates[i - 1]).inDays;
      if (diffDays == 1) {
        current++;
        if (current > best) best = current;
      } else if (diffDays > 1) {
        current = 1;
      }
    }
    return best;
  }

  /// Quantidade de capítulos/sessões registradas nos últimos 7 dias.
  int chaptersThisWeek({DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).toUtc().subtract(
      const Duration(days: 7),
    );
    return entries.where((e) => e.timestamp.isAfter(cutoff)).length;
  }

  /// Atividade dos últimos 7 dias (do mais antigo até hoje) para o mini-calendário.
  List<({String label, String dateKey, bool active, bool isToday})>
  last7DaysActivity({DateTime? now}) {
    const weekdayLabels = <int, String>{
      DateTime.monday: 'S',
      DateTime.tuesday: 'T',
      DateTime.wednesday: 'Q',
      DateTime.thursday: 'Q',
      DateTime.friday: 'S',
      DateTime.saturday: 'S',
      DateTime.sunday: 'D',
    };
    final ref = (now ?? DateTime.now()).toLocal();
    final today = DateTime(ref.year, ref.month, ref.day);
    return List.generate(7, (i) {
      final day = today.subtract(Duration(days: 6 - i));
      final key = formatReadingDayKey(day);
      return (
        label: weekdayLabels[day.weekday] ?? '•',
        dateKey: key,
        active: activeDays.contains(key),
        isToday: i == 6,
      );
    }, growable: false);
  }
}

class ReadingStreakController extends Notifier<ReadingStreakState> {
  static const int _maxHistoryEntries = 80;
  bool _hydratedStarted = false;
  bool _disposed = false;

  @override
  ReadingStreakState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_hydratedStarted) {
      _hydratedStarted = true;
      unawaited(_hydrate());
    }
    return const ReadingStreakState();
  }

  Future<void> _hydrate() async {
    try {
      final raw = await ref
          .read(readingHistoryPersistenceProvider)
          .readSnapshot();
      if (_disposed) return;
      if (raw == null || raw.trim().isEmpty) {
        state = ReadingStreakState(
          activeDays: state.activeDays,
          entries: state.entries,
          isHydrated: true,
        );
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        state = ReadingStreakState(
          activeDays: state.activeDays,
          entries: state.entries,
          isHydrated: true,
        );
        return;
      }

      final days = <String>{
        if (decoded['days'] is List)
          ...(decoded['days'] as List).whereType<String>(),
        ...state.activeDays,
      };
      final loadedEntries = <ReadingHistoryEntry>[];
      final seen = <String>{};
      for (final existing in state.entries) {
        if (seen.add(existing.dedupeKey)) loadedEntries.add(existing);
      }
      if (decoded['entries'] is List) {
        for (final item in decoded['entries'] as List) {
          if (item is Map<String, dynamic>) {
            final parsed = ReadingHistoryEntry.tryFromJson(item);
            if (parsed != null && seen.add(parsed.dedupeKey)) {
              loadedEntries.add(parsed);
            }
          }
        }
      }
      loadedEntries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      state = ReadingStreakState(
        activeDays: Set<String>.unmodifiable(days),
        entries: List<ReadingHistoryEntry>.unmodifiable(
          loadedEntries.take(_maxHistoryEntries),
        ),
        isHydrated: true,
      );
    } catch (_) {
      if (!_disposed) {
        state = ReadingStreakState(
          activeDays: state.activeDays,
          entries: state.entries,
          isHydrated: true,
        );
      }
    }
  }

  void recordRead({
    required WorkEntity work,
    required ChapterEntity chapter,
    required int page,
    DateTime? timestamp,
  }) {
    final now = (timestamp ?? DateTime.now()).toUtc();
    final dayKey = formatReadingDayKey(now);
    final entry = ReadingHistoryEntry(
      workCoordinate: work.coordinate,
      workTitle: work.title,
      coverUrl: work.coverUrl,
      chapterNumberRaw: chapter.chapterNumberRaw,
      page: page,
      timestamp: now,
    );

    final nextDays = Set<String>.of(state.activeDays)..add(dayKey);
    final nextEntries = <ReadingHistoryEntry>[
      entry,
      ...state.entries.where((e) => e.dedupeKey != entry.dedupeKey),
    ];

    state = ReadingStreakState(
      activeDays: Set<String>.unmodifiable(nextDays),
      entries: List<ReadingHistoryEntry>.unmodifiable(
        nextEntries.take(_maxHistoryEntries),
      ),
      isHydrated: true,
    );
    unawaited(_persist());
  }

  Future<void> removeEntry(String dedupeKey) async {
    final next = state.entries
        .where((e) => e.dedupeKey != dedupeKey)
        .toList(growable: false);
    state = ReadingStreakState(
      activeDays: state.activeDays,
      entries: List<ReadingHistoryEntry>.unmodifiable(next),
      isHydrated: true,
    );
    await _persist();
  }

  Future<void> clearHistory() async {
    state = ReadingStreakState(
      activeDays: state.activeDays,
      entries: const <ReadingHistoryEntry>[],
      isHydrated: true,
    );
    await _persist();
  }

  /// Restaura sequência de dias e histórico cronológico a partir de um backup `.json`.
  Future<void> restoreFromBackup({
    required Set<String> activeDays,
    required List<ReadingHistoryEntry> entries,
    bool replace = false,
  }) async {
    final nextDays = replace
        ? Set<String>.of(activeDays)
        : <String>{...state.activeDays, ...activeDays};

    final byKey = <String, ReadingHistoryEntry>{};
    if (!replace) {
      for (final e in state.entries) {
        byKey[e.dedupeKey] = e;
      }
    }
    for (final e in entries) {
      final existing = byKey[e.dedupeKey];
      if (existing == null || e.timestamp.isAfter(existing.timestamp)) {
        byKey[e.dedupeKey] = e;
      }
    }
    final sorted = byKey.values.toList(growable: false)
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    state = ReadingStreakState(
      activeDays: Set<String>.unmodifiable(nextDays),
      entries: List<ReadingHistoryEntry>.unmodifiable(
        sorted.take(_maxHistoryEntries),
      ),
      isHydrated: true,
    );
    await _persist();
  }

  Future<void> _persist() async {
    final payload = jsonEncode(<String, dynamic>{
      'v': 1,
      'days': state.activeDays.toList(growable: false),
      'entries': state.entries.map((e) => e.toJson()).toList(growable: false),
    });
    await ref.read(readingHistoryPersistenceProvider).writeSnapshot(payload);
  }
}

final readingStreakProvider =
    NotifierProvider<ReadingStreakController, ReadingStreakState>(
      ReadingStreakController.new,
    );

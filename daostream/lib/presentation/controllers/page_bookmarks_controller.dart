import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../data/datasources/cache_persistence.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';

final pageBookmarksPersistenceProvider = Provider<ICachePersistence>(
  (ref) => createDefaultCachePersistence(
    fileName: 'daostream_page_bookmarks_v1.json',
  ),
);

/// Marcador de uma página/cena favorita dentro de um capítulo no Leitor.
class PageBookmark {
  final String id; // '<chapterCoord>::<pageIndex>'
  final AddressableCoordinate workCoordinate;
  final String workTitle;
  final AddressableCoordinate chapterCoordinate;
  final String chapterNumberRaw;
  final int pageIndex;
  final String? imageUrl;
  final String note;
  final DateTime createdAt;

  const PageBookmark({
    required this.id,
    required this.workCoordinate,
    required this.workTitle,
    required this.chapterCoordinate,
    required this.chapterNumberRaw,
    required this.pageIndex,
    this.imageUrl,
    this.note = '',
    required this.createdAt,
  });

  static String buildId(String chapterKey, int pageIndex) =>
      '$chapterKey::$pageIndex';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'work': workCoordinate.toTagValue(),
    'workTitle': workTitle,
    'chapter': chapterCoordinate.toTagValue(),
    'chapterNum': chapterNumberRaw,
    'page': pageIndex,
    if (imageUrl != null && imageUrl!.isNotEmpty) 'imageUrl': imageUrl,
    if (note.isNotEmpty) 'note': note,
    'ts': createdAt.toUtc().millisecondsSinceEpoch,
  };

  static PageBookmark? tryFromJson(Map<String, dynamic> json) {
    final workRaw = json['work'];
    final chapRaw = json['chapter'];
    if (workRaw is! String || chapRaw is! String) return null;
    final workCoord = AddressableCoordinate.tryParse(workRaw);
    final chapCoord = AddressableCoordinate.tryParse(chapRaw);
    if (workCoord == null || chapCoord == null) return null;
    final page = json['page'] is num ? (json['page'] as num).toInt() : 0;
    final chapterNum = (json['chapterNum'] as String?)?.trim() ?? '?';
    final workTitle =
        (json['workTitle'] as String?)?.trim() ?? workCoord.identifier;
    final ts = json['ts'] is num ? (json['ts'] as num).toInt() : 0;
    final id = buildId(chapCoord.toTagValue(), page < 0 ? 0 : page);
    return PageBookmark(
      id: id,
      workCoordinate: workCoord,
      workTitle: workTitle.isEmpty ? workCoord.identifier : workTitle,
      chapterCoordinate: chapCoord,
      chapterNumberRaw: chapterNum,
      pageIndex: page < 0 ? 0 : page,
      imageUrl: (json['imageUrl'] as String?)?.trim(),
      note: (json['note'] as String?)?.trim() ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true),
    );
  }
}

class PageBookmarksState {
  final List<PageBookmark> items;
  final bool isHydrated;

  const PageBookmarksState({
    this.items = const <PageBookmark>[],
    this.isHydrated = false,
  });

  bool isBookmarked(String chapterKey, int pageIndex) {
    final targetId = PageBookmark.buildId(chapterKey, pageIndex);
    return items.any((b) => b.id == targetId);
  }

  List<PageBookmark> forWork(String workKey) => items
      .where((b) => b.workCoordinate.toTagValue() == workKey)
      .toList(growable: false);
}

class PageBookmarksController extends Notifier<PageBookmarksState> {
  static const int _maxBookmarks = 150;
  bool _hydrateStarted = false;
  bool _disposed = false;

  @override
  PageBookmarksState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (!_hydrateStarted) {
      _hydrateStarted = true;
      unawaited(_hydrate());
    }
    return const PageBookmarksState();
  }

  Future<void> _hydrate() async {
    try {
      final raw = await ref
          .read(pageBookmarksPersistenceProvider)
          .readSnapshot();
      if (_disposed) return;
      if (raw == null || raw.trim().isEmpty) {
        state = PageBookmarksState(items: state.items, isHydrated: true);
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        state = PageBookmarksState(items: state.items, isHydrated: true);
        return;
      }
      final seen = <String>{for (final b in state.items) b.id};
      final merged = <PageBookmark>[...state.items];
      for (final item in decoded['items'] as List) {
        if (item is Map<String, dynamic>) {
          final parsed = PageBookmark.tryFromJson(item);
          if (parsed != null && seen.add(parsed.id)) {
            merged.add(parsed);
          }
        }
      }
      merged.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      state = PageBookmarksState(
        items: List<PageBookmark>.unmodifiable(merged.take(_maxBookmarks)),
        isHydrated: true,
      );
    } catch (_) {
      if (!_disposed) {
        state = PageBookmarksState(items: state.items, isHydrated: true);
      }
    }
  }

  /// Alterna o marcador da página atual. Retorna `true` se marcou, `false` se removeu.
  Future<bool> toggleBookmark({
    required WorkEntity work,
    required ChapterEntity chapter,
    required int pageIndex,
    String? imageUrl,
    String note = '',
  }) async {
    final chapterKey = chapter.coordinate.toTagValue();
    final id = PageBookmark.buildId(chapterKey, pageIndex);
    final exists = state.items.any((b) => b.id == id);

    if (exists) {
      final next = state.items
          .where((b) => b.id != id)
          .toList(growable: false);
      state = PageBookmarksState(
        items: List<PageBookmark>.unmodifiable(next),
        isHydrated: true,
      );
      await _persist();
      return false;
    }

    final created = PageBookmark(
      id: id,
      workCoordinate: work.coordinate,
      workTitle: work.title,
      chapterCoordinate: chapter.coordinate,
      chapterNumberRaw: chapter.chapterNumberRaw,
      pageIndex: pageIndex,
      imageUrl: imageUrl,
      note: note.trim(),
      createdAt: DateTime.now().toUtc(),
    );
    final next = <PageBookmark>[created, ...state.items];
    state = PageBookmarksState(
      items: List<PageBookmark>.unmodifiable(next.take(_maxBookmarks)),
      isHydrated: true,
    );
    await _persist();
    return true;
  }

  Future<void> removeBookmark(String id) async {
    final next = state.items.where((b) => b.id != id).toList(growable: false);
    state = PageBookmarksState(
      items: List<PageBookmark>.unmodifiable(next),
      isHydrated: true,
    );
    await _persist();
  }

  /// Restaura marcadores de página a partir de um backup `.json`.
  Future<void> restoreFromBackup({
    required List<PageBookmark> items,
    bool replace = false,
  }) async {
    final byId = <String, PageBookmark>{};
    if (!replace) {
      for (final b in state.items) {
        byId[b.id] = b;
      }
    }
    for (final b in items) {
      final existing = byId[b.id];
      if (existing == null || b.createdAt.isAfter(existing.createdAt)) {
        byId[b.id] = b;
      }
    }
    final sorted = byId.values.toList(growable: false)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    state = PageBookmarksState(
      items: List<PageBookmark>.unmodifiable(sorted.take(_maxBookmarks)),
      isHydrated: true,
    );
    await _persist();
  }

  Future<void> _persist() async {
    final payload = jsonEncode(<String, dynamic>{
      'v': 1,
      'items': state.items.map((b) => b.toJson()).toList(growable: false),
    });
    await ref.read(pageBookmarksPersistenceProvider).writeSnapshot(payload);
  }
}

final pageBookmarksProvider =
    NotifierProvider<PageBookmarksController, PageBookmarksState>(
      PageBookmarksController.new,
    );

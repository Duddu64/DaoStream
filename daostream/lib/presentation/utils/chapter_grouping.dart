import '../../domain/entities/chapter.dart';

/// Normaliza códigos de idioma de capítulos (ex.: `pt-BR`, `pt_BR`, `EN-us`).
String normalizeChapterLanguageKey(String raw) {
  final cleaned = raw.trim().toLowerCase().replaceAll('_', '-');
  if (cleaned.isEmpty) return 'und';
  if (cleaned == 'pt' || cleaned.startsWith('pt-')) return 'pt-br';
  if (cleaned == 'en' || cleaned.startsWith('en-')) return 'en';
  if (cleaned == 'es' || cleaned.startsWith('es-')) return 'es';
  if (cleaned == 'ja' || cleaned == 'jp' || cleaned.startsWith('ja-')) {
    return 'ja';
  }
  return cleaned;
}

/// Rótulo compacto para exibição em chips e seletores (`PT-BR`, `EN`, `ES`, ...).
String formatChapterLanguageBadge(String raw) {
  final key = normalizeChapterLanguageKey(raw);
  return switch (key) {
    'pt-br' => 'PT-BR',
    'en' => 'EN',
    'es' => 'ES',
    'ja' => 'JA',
    'und' => '—',
    _ => key.toUpperCase(),
  };
}

int _languagePriority(String normalizedKey) {
  return switch (normalizedKey) {
    'pt-br' => 0,
    'en' => 1,
    'es' => 2,
    'ja' => 3,
    _ => 10,
  };
}

int compareLanguageKeys(String a, String b) {
  final pa = _languagePriority(a);
  final pb = _languagePriority(b);
  if (pa != pb) return pa.compareTo(pb);
  return a.compareTo(b);
}

/// Chave lógica que identifica o mesmo capítulo independente do idioma.
String chapterLogicalKey(ChapterEntity chapter) {
  final vol = (chapter.volume ?? '').trim().toLowerCase();
  final numKey = chapter.chapterNumberRaw.trim().toLowerCase();
  return vol.isEmpty ? 'c:$numKey' : 'v:$vol|c:$numKey';
}

/// Grupo de traduções de um mesmo capítulo (ex.: Cap. 1 em `PT-BR` e `EN`).
class ChapterGroup {
  final String logicalKey;
  final String chapterNumberRaw;
  final double chapterNumber;
  final String? volume;
  final List<ChapterEntity> translations;

  const ChapterGroup({
    required this.logicalKey,
    required this.chapterNumberRaw,
    required this.chapterNumber,
    required this.volume,
    required this.translations,
  });

  bool get isMultilingual => translations.length > 1;

  /// Seleciona a melhor tradução conforme o idioma filtrado ou prioridade padrão (`PT-BR` > `EN`).
  ChapterEntity preferredTranslation({String? preferredLangKey}) {
    if (preferredLangKey != null) {
      final norm = normalizeChapterLanguageKey(preferredLangKey);
      for (final ch in translations) {
        if (normalizeChapterLanguageKey(ch.language) == norm) {
          return ch;
        }
      }
    }
    return translations.first;
  }
}

/// Extrai idiomas distintos disponíveis na lista de capítulos, ordenados (`PT-BR`, `EN`, ...).
List<String> extractAvailableChapterLanguages(List<ChapterEntity> chapters) {
  final langs = <String>{};
  for (final ch in chapters) {
    langs.add(normalizeChapterLanguageKey(ch.language));
  }
  final sorted = langs.toList()..sort(compareLanguageKeys);
  return List<String>.unmodifiable(sorted);
}

/// Agrupa capítulos pelo número (e volume, se houver), ordenando traduções por prioridade
/// (`PT-BR` primeiro, depois `EN`, depois alfabético).
///
/// Quando [filterLangKey] é informado, mantém apenas traduções daquele idioma.
List<ChapterGroup> groupChaptersByNumber(
  List<ChapterEntity> chapters, {
  String? filterLangKey,
}) {
  final normalizedFilter = filterLangKey == null
      ? null
      : normalizeChapterLanguageKey(filterLangKey);

  final byKey = <String, List<ChapterEntity>>{};
  for (final ch in chapters) {
    if (normalizedFilter != null &&
        normalizeChapterLanguageKey(ch.language) != normalizedFilter) {
      continue;
    }
    final key = chapterLogicalKey(ch);
    byKey.putIfAbsent(key, () => <ChapterEntity>[]).add(ch);
  }

  final groups = <ChapterGroup>[];
  for (final entry in byKey.entries) {
    final translations = entry.value.toList()
      ..sort((a, b) {
        final langCmp = compareLanguageKeys(
          normalizeChapterLanguageKey(a.language),
          normalizeChapterLanguageKey(b.language),
        );
        if (langCmp != 0) return langCmp;
        return b.publishedAt.compareTo(a.publishedAt);
      });

    // Dedup quando o mesmo idioma aparece repetido (mantém mais recente).
    final dedupByLang = <String, ChapterEntity>{};
    for (final ch in translations) {
      final langKey = normalizeChapterLanguageKey(ch.language);
      dedupByLang.putIfAbsent(langKey, () => ch);
    }
    final uniqueTranslations = dedupByLang.values.toList(growable: false);
    final lead = uniqueTranslations.first;

    groups.add(
      ChapterGroup(
        logicalKey: entry.key,
        chapterNumberRaw: lead.chapterNumberRaw,
        chapterNumber: lead.chapterNumber,
        volume: lead.volume,
        translations: List<ChapterEntity>.unmodifiable(uniqueTranslations),
      ),
    );
  }

  groups.sort((a, b) {
    final cmp = a.chapterNumber.compareTo(b.chapterNumber);
    if (cmp != 0) return cmp;
    return a.chapterNumberRaw.compareTo(b.chapterNumberRaw);
  });

  return List<ChapterGroup>.unmodifiable(groups);
}

/// Retorna todas as traduções disponíveis para o mesmo capítulo de [current].
List<ChapterEntity> findAlternativeTranslations(
  List<ChapterEntity> allChapters,
  ChapterEntity current,
) {
  if (allChapters.isEmpty) return <ChapterEntity>[current];
  final targetKey = chapterLogicalKey(current);
  final matches = allChapters
      .where((c) => chapterLogicalKey(c) == targetKey)
      .toList();
  if (matches.isEmpty) return <ChapterEntity>[current];

  matches.sort((a, b) {
    final langCmp = compareLanguageKeys(
      normalizeChapterLanguageKey(a.language),
      normalizeChapterLanguageKey(b.language),
    );
    if (langCmp != 0) return langCmp;
    return b.publishedAt.compareTo(a.publishedAt);
  });

  final byLang = <String, ChapterEntity>{};
  for (final ch in matches) {
    final langKey = normalizeChapterLanguageKey(ch.language);
    if (ch.coordinate == current.coordinate) {
      byLang[langKey] = ch;
    } else {
      byLang.putIfAbsent(langKey, () => ch);
    }
  }
  return List<ChapterEntity>.unmodifiable(byLang.values);
}

/// Encontra o capítulo anterior (`delta = -1`) ou próximo (`delta = 1`) evitando
/// saltar entre traduções diferentes do mesmo número de capítulo.
///
/// Prioriza sempre manter o mesmo idioma de [current]; caso o capítulo vizinho
/// não tenha tradução naquele idioma, usa a tradução preferida disponível.
ChapterEntity? findAdjacentChapterForLanguage(
  List<ChapterEntity> allChapters,
  ChapterEntity current,
  int delta,
) {
  if (allChapters.isEmpty || delta == 0) return null;

  final groups = groupChaptersByNumber(allChapters);
  final currentKey = chapterLogicalKey(current);
  final currentLang = normalizeChapterLanguageKey(current.language);

  final currentGroupIndex = groups.indexWhere((g) => g.logicalKey == currentKey);
  if (currentGroupIndex < 0) return null;

  final targetIndex = currentGroupIndex + delta;
  if (targetIndex < 0 || targetIndex >= groups.length) return null;

  return groups[targetIndex].preferredTranslation(
    preferredLangKey: currentLang,
  );
}

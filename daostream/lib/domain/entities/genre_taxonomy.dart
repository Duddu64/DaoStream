import 'genre.dart';

/// Vocabulário controlado de gêneros e demografias para mangá/manhwa/manhua.
///
/// Padroniza slugs em inglês (`kebab-case`) para interoperabilidade entre clientes
/// NOSTR, mantendo tradução localizada (PT-BR) e normalização de sinônimos.
abstract final class GenreTaxonomy {
  static const Map<String, String> canonicalLabelsPtBr = <String, String>{
    'action': 'Ação',
    'adventure': 'Aventura',
    'comedy': 'Comédia',
    'cultivation': 'Cultivo (Xianxia/Xuanhuan)',
    'drama': 'Drama',
    'fantasy': 'Fantasia',
    'historical': 'Histórico',
    'horror': 'Terror',
    'isekai': 'Isekai',
    'josei': 'Josei',
    'martial-arts': 'Artes Marciais',
    'murim': 'Murim',
    'mystery': 'Mistério',
    'psychological': 'Psicológico',
    'regression': 'Regressão',
    'romance': 'Romance',
    'sci-fi': 'Ficção Científica',
    'seinen': 'Seinen',
    'shoujo': 'Shoujo',
    'shounen': 'Shounen',
    'slice-of-life': 'Cotidiano',
    'sports': 'Esportes',
    'supernatural': 'Sobrenatural',
    'system': 'Sistema / LitRPG',
    'thriller': 'Suspense',
  };

  static const Map<String, String> _aliases = <String, String>{
    'acao': 'action',
    'ação': 'action',
    'aventura': 'adventure',
    'comedia': 'comedy',
    'comédia': 'comedy',
    'cultivo': 'cultivation',
    'xianxia': 'cultivation',
    'xuanhuan': 'cultivation',
    'fantasia': 'fantasy',
    'historico': 'historical',
    'histórico': 'historical',
    'terror': 'horror',
    'artes marciais': 'martial-arts',
    'artes-marciais': 'martial-arts',
    'martial arts': 'martial-arts',
    'misterio': 'mystery',
    'mistério': 'mystery',
    'psicologico': 'psychological',
    'psicológico': 'psychological',
    'regressao': 'regression',
    'regressão': 'regression',
    'ficcao cientifica': 'sci-fi',
    'ficção científica': 'sci-fi',
    'scifi': 'sci-fi',
    'science-fiction': 'sci-fi',
    'cotidiano': 'slice-of-life',
    'slice of life': 'slice-of-life',
    'esportes': 'sports',
    'sobrenatural': 'supernatural',
    'sistema': 'system',
    'litrpg': 'system',
    'suspense': 'thriller',
  };

  /// Normaliza uma tag recebida para um slug canônico, se reconhecida.
  /// Retorna `null` caso não faça parte do vocabulário controlado de gêneros.
  static String? normalizeCanonicalSlug(String raw) {
    final cleaned = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.isEmpty) return null;

    if (canonicalLabelsPtBr.containsKey(cleaned)) return cleaned;

    final aliased = _aliases[cleaned];
    if (aliased != null) return aliased;

    final hyphenated = cleaned.replaceAll(' ', '-');
    if (canonicalLabelsPtBr.containsKey(hyphenated)) return hyphenated;

    return null;
  }

  static GenreEntity? toCanonicalGenre(String raw) {
    final slug = normalizeCanonicalSlug(raw);
    if (slug == null) return null;
    return GenreEntity(
      id: slug,
      name: canonicalLabelsPtBr[slug] ?? slug,
    );
  }

  static List<GenreEntity> allCanonicalGenres() => canonicalLabelsPtBr.entries
      .map((e) => GenreEntity(id: e.key, name: e.value))
      .toList(growable: false);
}

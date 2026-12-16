import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/nostr/nostr_parsers.dart';
import '../../core/observability/app_logger.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import '../../presentation/controllers/preferences_controller.dart';
import '../../presentation/utils/chapter_grouping.dart';
import 'chapter_source.dart';

export 'chapter_source.dart';

/// Resultado da resolução de páginas de um capítulo para o [ReaderScreen].
class ResolvedChapterPages {
  final List<MediaAsset> pages;
  final String sourceLabel;
  final bool isExternalOnly;
  final String? externalUrl;
  final String? errorMessage;

  const ResolvedChapterPages({
    required this.pages,
    required this.sourceLabel,
    this.isExternalOnly = false,
    this.externalUrl,
    this.errorMessage,
  });

  bool get hasPages => pages.isNotEmpty;
}

/// Contrato plugável (inspirado no `kotatsu-parsers`) para resolver páginas de
/// leitura a partir de eventos NOSTR (`imeta`), MangaDex At-Home ou outras fontes.
abstract class IChapterPageResolver {
  /// Indica rapidamente se este capítulo já possui páginas locais/síncronas ou
  /// exige resolução assíncrona remota.
  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  });

  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  });
}

class _CachedResolution {
  final ResolvedChapterPages result;
  final DateTime cachedAt;

  const _CachedResolution(this.result, this.cachedAt);
}

/// Resolvedor padrão do DaoStream:
/// 1. Prioriza páginas nativas `imeta` publicadas no NOSTR / Blossom (custo zero);
/// 2. Resolve capítulos hospedados no MangaDex ao vivo via `/at-home/server/{id}`
///    usando `i: mangadex:<uuid>`, URL `mangadex.org/chapter/<uuid>` ou busca
///    automática pelo `mangadex:<work_uuid>` + número do capítulo + idioma;
/// 3. Quando nenhuma fonte hospeda imagens (ex.: capítulos exclusivos de Webnovel
///    ou MangaPlus), retorna `isExternalOnly: true` com o link oficial validado.
class MangaDexChapterPageResolver implements IChapterPageResolver {
  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _mangaDexChapterUrlPattern = RegExp(
    r'^https://(?:www\.)?mangadex\.org/chapter/([0-9a-fA-F-]{36})(?:[/?#].*)?$',
  );
  static final RegExp _mangaDexTitleUrlPattern = RegExp(
    r'^https://(?:www\.)?mangadex\.org/title/([0-9a-fA-F-]{36})(?:[/?#].*)?$',
  );

  static const String _apiBase = 'https://api.mangadex.org';
  static const Map<String, String> _headers = <String, String>{
    'Accept': 'application/json',
    'User-Agent': 'DaoStream/0.1 (Flutter NOSTR Reader)',
  };

  final http.Client _client;
  final Duration cacheTtl;
  final Duration baseRetryDelay;
  final AppLogger? _logger;
  final Map<String, _CachedResolution> _cache = <String, _CachedResolution>{};

  MangaDexChapterPageResolver({
    http.Client? client,
    this.cacheTtl = const Duration(minutes: 10),
    this.baseRetryDelay = const Duration(milliseconds: 600),
    AppLogger? logger,
  }) : _client = client ?? http.Client(),
       _logger = logger;

  /// Executa GET com backoff exponencial em HTTP 429 / 503 (respeitando `Retry-After`).
  Future<http.Response> _getWithBackoff(
    Uri uri, {
    required Duration timeout,
    int maxAttempts = 3,
  }) async {
    late http.Response lastResponse;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      lastResponse = await _client.get(uri, headers: _headers).timeout(timeout);
      if (lastResponse.statusCode != 429 && lastResponse.statusCode != 503) {
        return lastResponse;
      }
      if (attempt + 1 >= maxAttempts) break;

      final retryAfterRaw = lastResponse.headers['retry-after'];
      final retryAfterSec = retryAfterRaw != null
          ? int.tryParse(retryAfterRaw.trim())
          : null;
      final delay = retryAfterSec != null && retryAfterSec > 0
          ? Duration(seconds: retryAfterSec.clamp(1, 15))
          : baseRetryDelay * (1 << attempt);

      _logger?.warning(
        'MangaDexResolver',
        'HTTP ${lastResponse.statusCode} em ${uri.path}; aguardando ${delay.inMilliseconds}ms (tentativa ${attempt + 1}/$maxAttempts)',
      );
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
    }
    return lastResponse;
  }

  /// Extrai o UUID de capítulo MangaDex se presente nas tags `i` ou na URL `r`.
  static String? extractMangaDexChapterId(ChapterEntity chapter) {
    for (final ext in chapter.externalIds) {
      if (ext.provider == 'mangadex' && _uuidPattern.hasMatch(ext.value)) {
        return ext.value.toLowerCase();
      }
    }
    final url = chapter.externalUrl;
    if (url != null) {
      final match = _mangaDexChapterUrlPattern.firstMatch(url.trim());
      if (match != null) {
        final candidate = match.group(1)!;
        if (_uuidPattern.hasMatch(candidate)) return candidate.toLowerCase();
      }
    }
    return null;
  }

  /// Extrai o UUID da obra no MangaDex a partir de `work.externalIds`,
  /// `work.officialLinks` ou `work.id` (`mangadex-<uuid>`).
  static String? extractMangaDexWorkId(WorkEntity work) {
    for (final ext in work.externalIds) {
      if (ext.provider == 'mangadex' && _uuidPattern.hasMatch(ext.value)) {
        return ext.value.toLowerCase();
      }
    }
    for (final link in work.officialLinks) {
      final match = _mangaDexTitleUrlPattern.firstMatch(link.trim());
      if (match != null) {
        final candidate = match.group(1)!;
        if (_uuidPattern.hasMatch(candidate)) return candidate.toLowerCase();
      }
    }
    if (work.id.startsWith('mangadex-')) {
      final suffix = work.id.substring('mangadex-'.length).trim();
      if (_uuidPattern.hasMatch(suffix)) return suffix.toLowerCase();
    }
    return null;
  }

  @override
  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) {
    if (chapter.pages.isNotEmpty) return false;
    return extractMangaDexChapterId(chapter) != null ||
        extractMangaDexWorkId(work) != null;
  }

  @override
  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) async {
    // 1. Páginas nativas (NOSTR / Blossom imeta) — instantâneo.
    if (chapter.pages.isNotEmpty) {
      return ResolvedChapterPages(
        pages: chapter.pages,
        sourceLabel: 'NOSTR / Blossom',
      );
    }

    final cacheKey = '${chapter.coordinate.toTagValue()}|saver=$dataSaver';
    if (!forceRefresh) {
      final cached = _cache[cacheKey];
      if (cached != null &&
          DateTime.now().difference(cached.cachedAt) < cacheTtl) {
        return cached.result;
      }
    }

    // 2. Capítulo apontando diretamente para MangaDex (UUID).
    String? mdChapterId = extractMangaDexChapterId(chapter);

    // 3. Fallback inteligente: busca capítulo hospedado no feed MangaDex da obra
    //    (útil quando o evento do bot apontou para link externo tipo Webnovel,
    //    mas existe scan hospedada para o mesmo número/idioma no MangaDex).
    if (mdChapterId == null) {
      final mdWorkId = extractMangaDexWorkId(work);
      if (mdWorkId != null) {
        mdChapterId = await _findHostedChapterIdOnMangaDex(
          workId: mdWorkId,
          chapterNumberRaw: chapter.chapterNumberRaw,
          language: chapter.language,
        );
      }
    }

    if (mdChapterId == null) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'Fonte oficial externa',
        isExternalOnly: chapter.externalUrl != null,
        externalUrl: chapter.externalUrl,
      );
    }

    try {
      final resolved = await _fetchAtHomePages(
        chapterId: mdChapterId,
        dataSaver: dataSaver,
        fallbackExternalUrl: chapter.externalUrl,
      );
      if (resolved.hasPages) {
        _cache[cacheKey] = _CachedResolution(resolved, DateTime.now());
      }
      return resolved;
    } catch (e) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'MangaDex',
        isExternalOnly: chapter.externalUrl != null,
        externalUrl: chapter.externalUrl,
        errorMessage: 'Não foi possível carregar as páginas do MangaDex: $e',
      );
    }
  }

  Future<String?> _findHostedChapterIdOnMangaDex({
    required String workId,
    required String chapterNumberRaw,
    required String language,
  }) async {
    final normLang = normalizeChapterLanguageKey(language);
    final candidateLangs = <String>[
      if (normLang != 'und') normLang,
      if (normLang != 'pt-br') 'pt-br',
      if (normLang != 'en') 'en',
    ];

    for (final lang in candidateLangs) {
      final uri = Uri.parse('$_apiBase/manga/$workId/feed').replace(
        queryParameters: <String, dynamic>{
          'chapter': chapterNumberRaw.trim(),
          'translatedLanguage[]': [lang],
          'includeExternalUrl': '0',
          'order[readableAt]': 'desc',
          'limit': '10',
        },
      );
      try {
        final response = await _getWithBackoff(
          uri,
          timeout: const Duration(seconds: 10),
        );
        if (response.statusCode != 200) continue;
        final body = jsonDecode(response.body);
        if (body is! Map<String, dynamic>) continue;
        final data = body['data'];
        if (data is! List) continue;
        for (final item in data) {
          if (item is! Map<String, dynamic>) continue;
          final id = item['id'];
          final attrs = item['attributes'];
          if (id is! String || attrs is! Map<String, dynamic>) continue;
          final extUrl = attrs['externalUrl'];
          final pagesCount = attrs['pages'];
          final hasExt = extUrl is String && extUrl.trim().isNotEmpty;
          final count = pagesCount is num ? pagesCount.toInt() : 0;
          if (!hasExt && count > 0 && _uuidPattern.hasMatch(id)) {
            return id.toLowerCase();
          }
        }
      } catch (e) {
        _logger?.warning(
          'MangaDexResolver',
          'Falha ao consultar feed MangaDex ($lang): $e',
        );
      }
    }
    return null;
  }

  Future<ResolvedChapterPages> _fetchAtHomePages({
    required String chapterId,
    required bool dataSaver,
    String? fallbackExternalUrl,
  }) async {
    final uri = Uri.parse('$_apiBase/at-home/server/$chapterId');
    final response = await _getWithBackoff(
      uri,
      timeout: const Duration(seconds: 12),
    );

    if (response.statusCode != 200) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'MangaDex',
        isExternalOnly: fallbackExternalUrl != null,
        externalUrl: fallbackExternalUrl,
        errorMessage: 'MangaDex respondeu HTTP ${response.statusCode}.',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'MangaDex',
        isExternalOnly: fallbackExternalUrl != null,
        externalUrl: fallbackExternalUrl,
        errorMessage: 'Resposta inválida do servidor MangaDex At-Home.',
      );
    }

    final baseUrlRaw = decoded['baseUrl'];
    final chapterMap = decoded['chapter'];
    if (baseUrlRaw is! String || chapterMap is! Map<String, dynamic>) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'MangaDex',
        isExternalOnly: fallbackExternalUrl != null,
        externalUrl: fallbackExternalUrl,
      );
    }

    final safeBase = NostrUrlValidator.sanitizeHttpsUrl(baseUrlRaw);
    final hash = chapterMap['hash'];
    if (safeBase == null || hash is! String || hash.trim().isEmpty) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'MangaDex',
        isExternalOnly: fallbackExternalUrl != null,
        externalUrl: fallbackExternalUrl,
      );
    }

    final cleanBase = safeBase.endsWith('/')
        ? safeBase.substring(0, safeBase.length - 1)
        : safeBase;
    final cleanHash = hash.trim();

    final originalFiles = (chapterMap['data'] as List? ?? const [])
        .whereType<String>()
        .where((f) => f.trim().isNotEmpty)
        .toList(growable: false);
    final saverFiles = (chapterMap['dataSaver'] as List? ?? const [])
        .whereType<String>()
        .where((f) => f.trim().isNotEmpty)
        .toList(growable: false);

    final useSaver = dataSaver && saverFiles.isNotEmpty;
    final primaryFiles = useSaver
        ? saverFiles
        : (originalFiles.isNotEmpty ? originalFiles : saverFiles);
    final primarySegment = useSaver || originalFiles.isEmpty
        ? 'data-saver'
        : 'data';

    if (primaryFiles.isEmpty) {
      return ResolvedChapterPages(
        pages: const <MediaAsset>[],
        sourceLabel: 'MangaDex',
        isExternalOnly: fallbackExternalUrl != null,
        externalUrl: fallbackExternalUrl,
      );
    }

    final assets = <MediaAsset>[];
    for (var i = 0; i < primaryFiles.length; i++) {
      final primaryUrl = '$cleanBase/$primarySegment/$cleanHash/${primaryFiles[i]}';
      final fallbacks = <String>[];
      if (useSaver && i < originalFiles.length) {
        fallbacks.add('$cleanBase/data/$cleanHash/${originalFiles[i]}');
      } else if (!useSaver && i < saverFiles.length) {
        fallbacks.add('$cleanBase/data-saver/$cleanHash/${saverFiles[i]}');
      }
      assets.add(
        MediaAsset(
          url: primaryUrl,
          fallbackUrls: List<String>.unmodifiable(fallbacks),
        ),
      );
    }

    return ResolvedChapterPages(
      pages: List<MediaAsset>.unmodifiable(assets),
      sourceLabel: useSaver ? 'MangaDex (Data Saver)' : 'MangaDex (Original)',
    );
  }
}

final _mangaDexChapterSourceProvider = Provider<MangaDexChapterSource>(
  (ref) => MangaDexChapterSource(
    resolver: MangaDexChapterPageResolver(logger: ref.read(appLoggerProvider)),
  ),
);

/// Lista de conectores plugáveis (`IChapterSource`) disponíveis neste binário.
final registeredChapterSourcesProvider = Provider<List<IChapterSource>>((ref) {
  return <IChapterSource>[
    const NostrBlossomChapterSource(),
    ref.watch(_mangaDexChapterSourceProvider),
  ];
});

/// Registro reativo de fontes plugáveis combinando flag de build
/// (`ENABLE_THIRD_PARTY_SOURCES`) e preferências do usuário (`disabledSourceIds`).
final chapterSourceRegistryProvider = Provider<ChapterSourceRegistry>((ref) {
  final config = ref.watch(appConfigProvider);
  final disabledSourceIds = ref.watch(
    appPreferencesProvider.select((p) => p.disabledSourceIds),
  );
  final sources = ref.watch(registeredChapterSourcesProvider);
  return ChapterSourceRegistry(
    sources: sources,
    allowThirdPartySources: config.enableThirdPartySources,
    disabledSourceIds: disabledSourceIds,
  );
});

final chapterPageResolverProvider = Provider<IChapterPageResolver>(
  (ref) => RegistryChapterPageResolver(
    registry: ref.watch(chapterSourceRegistryProvider),
  ),
);

import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import 'chapter_page_resolver.dart';

/// Metadados descritivos de uma fonte de leitura plugável ([IChapterSource]).
class ChapterSourceMetadata {
  final String id;
  final String displayName;
  final String description;
  final bool isThirdParty;
  final bool supportsDataSaver;

  const ChapterSourceMetadata({
    required this.id,
    required this.displayName,
    required this.description,
    required this.isThirdParty,
    this.supportsDataSaver = false,
  });
}

/// Contrato plugável (`ISource`) para isolar cada provedor de páginas de capítulo.
///
/// Permite:
/// - Priorizar páginas nativas NOSTR/Blossom (`imeta`);
/// - Isolar conectores de terceiros (ex.: MangaDex) atrás de flags de build
///   (`--dart-define=ENABLE_THIRD_PARTY_SOURCES=false`) e preferências do usuário;
/// - Plugar novos conectores no futuro sem acoplar `ReaderScreen` ou downloads.
abstract class IChapterSource {
  ChapterSourceMetadata get metadata;

  /// `false` para fontes locais/embutidas (ex.: tags `imeta` no evento NOSTR);
  /// `true` para fontes que exigem consulta assíncrona remota.
  bool get isRemote;

  /// Informa se esta fonte sabe lidar com o par `(work, chapter)`.
  bool canHandle({
    required WorkEntity work,
    required ChapterEntity chapter,
  });

  /// Resolve a lista de [MediaAsset] das páginas deste capítulo.
  Future<ResolvedChapterPages> resolvePages({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  });
}

/// Fonte nativa do DaoStream: lê páginas `imeta` hospedadas via NOSTR / Blossom.
class NostrBlossomChapterSource implements IChapterSource {
  static const String sourceId = 'nostr_blossom';

  const NostrBlossomChapterSource();

  @override
  ChapterSourceMetadata get metadata => const ChapterSourceMetadata(
    id: sourceId,
    displayName: 'NOSTR / Blossom',
    description: 'Páginas nativas publicadas em eventos NOSTR (imeta / Blossom)',
    isThirdParty: false,
    supportsDataSaver: false,
  );

  @override
  bool get isRemote => false;

  @override
  bool canHandle({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) => chapter.pages.isNotEmpty;

  @override
  Future<ResolvedChapterPages> resolvePages({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) async {
    return ResolvedChapterPages(
      pages: chapter.pages,
      sourceLabel: metadata.displayName,
    );
  }
}

/// Fonte plugável de terceiros para o MangaDex (At-Home + fallback por `i: mangadex:<uuid>`).
class MangaDexChapterSource implements IChapterSource {
  static const String sourceId = 'mangadex';

  final MangaDexChapterPageResolver _resolver;

  MangaDexChapterSource({MangaDexChapterPageResolver? resolver})
    : _resolver = resolver ?? MangaDexChapterPageResolver();

  @override
  ChapterSourceMetadata get metadata => const ChapterSourceMetadata(
    id: sourceId,
    displayName: 'MangaDex',
    description: 'Resolvedor remoto via MangaDex At-Home (com Data Saver e backoff)',
    isThirdParty: true,
    supportsDataSaver: true,
  );

  @override
  bool get isRemote => true;

  @override
  bool canHandle({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) {
    if (chapter.pages.isNotEmpty) return false;
    return _resolver.canResolveRemotely(work: work, chapter: chapter);
  }

  @override
  Future<ResolvedChapterPages> resolvePages({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) {
    return _resolver.resolve(
      work: work,
      chapter: chapter,
      dataSaver: dataSaver,
      forceRefresh: forceRefresh,
    );
  }
}

/// Registro central de fontes plugáveis com suporte a:
/// - Bloqueio em tempo de build de fontes de terceiros (`allowThirdPartySources`);
/// - Habilitação/desabilitação individual por preferência do usuário (`disabledSourceIds`).
class ChapterSourceRegistry {
  final List<IChapterSource> _sources;
  final bool allowThirdPartySources;
  final Set<String> disabledSourceIds;

  ChapterSourceRegistry({
    required List<IChapterSource> sources,
    this.allowThirdPartySources = true,
    Set<String> disabledSourceIds = const <String>{},
  }) : _sources = List<IChapterSource>.unmodifiable(sources),
       disabledSourceIds = Set<String>.unmodifiable(
         disabledSourceIds.map((e) => e.trim().toLowerCase()),
       );

  /// Todas as fontes registradas no binário.
  List<IChapterSource> get allSources => _sources;

  /// Fontes permitidas pela política de build atual.
  List<IChapterSource> get availableSources => _sources
      .where((s) => allowThirdPartySources || !s.metadata.isThirdParty)
      .toList(growable: false);

  /// Fontes efetivamente ativas (permitidas pelo build e não desabilitadas pelo usuário).
  List<IChapterSource> get activeSources => availableSources
      .where((s) => !s.metadata.isThirdParty || !isSourceDisabled(s.metadata.id))
      .toList(growable: false);

  bool isSourceDisabled(String sourceId) =>
      disabledSourceIds.contains(sourceId.trim().toLowerCase());

  bool isSourceActive(String sourceId) {
    final norm = sourceId.trim().toLowerCase();
    return activeSources.any((s) => s.metadata.id.toLowerCase() == norm);
  }

  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) {
    if (chapter.pages.isNotEmpty) return false;
    for (final source in activeSources) {
      if (source.isRemote && source.canHandle(work: work, chapter: chapter)) {
        return true;
      }
    }
    return false;
  }

  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) async {
    String? lastError;
    String? lastSourceLabel;

    for (final source in activeSources) {
      if (!source.canHandle(work: work, chapter: chapter)) continue;
      final resolved = await source.resolvePages(
        work: work,
        chapter: chapter,
        dataSaver: dataSaver,
        forceRefresh: forceRefresh,
      );
      if (resolved.hasPages) {
        return resolved;
      }
      if (resolved.errorMessage != null && resolved.errorMessage!.isNotEmpty) {
        lastError = resolved.errorMessage;
        lastSourceLabel = resolved.sourceLabel;
      }
    }

    return ResolvedChapterPages(
      pages: const <MediaAsset>[],
      sourceLabel: lastSourceLabel ?? 'Fonte oficial externa',
      isExternalOnly: chapter.externalUrl != null,
      externalUrl: chapter.externalUrl,
      errorMessage: lastError,
    );
  }
}

/// Adaptador que expõe o [ChapterSourceRegistry] através da interface [IChapterPageResolver].
class RegistryChapterPageResolver implements IChapterPageResolver {
  final ChapterSourceRegistry registry;

  const RegistryChapterPageResolver({required this.registry});

  @override
  bool canResolveRemotely({
    required WorkEntity work,
    required ChapterEntity chapter,
  }) => registry.canResolveRemotely(work: work, chapter: chapter);

  @override
  Future<ResolvedChapterPages> resolve({
    required WorkEntity work,
    required ChapterEntity chapter,
    bool dataSaver = false,
    bool forceRefresh = false,
  }) => registry.resolve(
    work: work,
    chapter: chapter,
    dataSaver: dataSaver,
    forceRefresh: forceRefresh,
  );
}

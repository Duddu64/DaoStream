import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../domain/entities/community_theme.dart';
import '../../domain/repositories/theme_store_repository.dart';
import '../../domain/services/nostr_signer.dart';
import '../../presentation/theme/theme_factory.dart';
import '../datasources/local_event_store.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/community_theme_mapper.dart';

class ThemeStoreRepository implements IThemeStoreRepository {
  final INostrDataSource _dataSource;
  final ILocalEventStore _localStore;
  final CommunityThemeMapper _mapper;

  ThemeStoreRepository(
    this._dataSource, {
    required ILocalEventStore localStore,
    CommunityThemeMapper? mapper,
  }) : _localStore = localStore,
       _mapper = mapper ?? CommunityThemeMapper();

  @override
  Stream<CommunityThemeEntity> listenToCommunityThemes({
    int limit = 60,
    List<String>? tags,
  }) async* {
    await _dataSource.initRelays();

    final filter = NostrFilter(
      kinds: const [NostrKinds.daoStreamTheme],
      t: tags != null && tags.isNotEmpty ? tags : null,
      limit: limit,
    );

    await for (final event in _dataSource.subscribeFilters([filter])) {
      if (!_localStore.upsertEvent(event)) continue;
      final theme = _mapper.tryFromNostrEvent(event);
      if (theme != null) {
        yield theme;
      }
    }
  }

  @override
  Future<CommunityThemeEntity> publishTheme({
    required NostrSigner signer,
    required String slug,
    required String name,
    required String description,
    required DaoThemeConfig config,
    List<String> tags = const [],
  }) async {
    await _dataSource.initRelays();

    final cleanSlug = _normalizeSlug(slug.isEmpty ? name : slug);
    final payload = _mapper.toEventPayload(
      slug: cleanSlug,
      name: name,
      description: description,
      config: config,
      tags: tags,
    );

    final signed = await _dataSource.publishEvent(
      kind: NostrKinds.daoStreamTheme,
      content: payload.content,
      tags: payload.tags,
      signer: signer,
    );

    _localStore.upsertEvent(signed);

    final parsed = _mapper.tryFromNostrEvent(signed);
    if (parsed == null) {
      throw StateError('Falha ao serializar evento kind: 35004 do tema.');
    }
    return parsed;
  }

  String _normalizeSlug(String raw) {
    final ascii = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (ascii.isEmpty) {
      return 'theme-${DateTime.now().millisecondsSinceEpoch}';
    }
    return ascii.length > 48 ? ascii.substring(0, 48) : ascii;
  }
}

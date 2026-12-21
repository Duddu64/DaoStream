import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/datasources/cache_persistence.dart';
import '../../data/datasources/local_event_store.dart';
import '../../data/datasources/local_event_store_factory.dart';
import '../../data/datasources/nostr_data_source.dart';
import '../../data/mappers/chapter_mapper.dart';
import '../../data/mappers/work_mapper.dart';
import '../../data/repositories/feed.dart';
import '../../data/repositories/interaction_repository.dart';
import '../../data/repositories/library_repository.dart';
import '../../data/repositories/profile_repository.dart';
import '../../data/repositories/theme_store_repository.dart';
import '../../data/repositories/work_repository.dart';
import '../../data/services/auth.dart';
import '../../data/services/blossom_client.dart';
import '../../data/services/nip05_verifier.dart';
import '../../data/services/nip17_dm_service.dart';
import '../../data/services/outbox_router.dart';
import '../../data/services/zap_service.dart';
import '../../domain/repositories/feed_repository.dart';
import '../../domain/repositories/interaction_repository.dart';
import '../../domain/repositories/library_repository.dart';
import '../../domain/repositories/profile_repository.dart';
import '../../domain/repositories/theme_store_repository.dart';
import '../../domain/repositories/work_repository.dart';
import '../config/app_config.dart';
import '../crypto/catalog_envelope_crypto.dart';
import '../nostr/nostr_event_validator.dart';
import '../observability/app_logger.dart';
import '../observability/relay_telemetry.dart';

final appConfigProvider = Provider<AppConfig>(
  (ref) => AppConfig.fromEnvironment(),
);

final appLoggerProvider = Provider<AppLogger>((ref) {
  final config = ref.read(appConfigProvider);
  return AppLogger(verbose: config.enableVerboseLogs);
});

final catalogKeyRingProvider = Provider<CatalogKeyRing>(
  (ref) => CatalogKeyRing(),
);

final relayTelemetryProvider = Provider<RelayTelemetry>((ref) {
  final config = ref.read(appConfigProvider);
  final telemetry = RelayTelemetry()..registerRelays(config.bootstrapRelays);
  ref.onDispose(telemetry.dispose);
  return telemetry;
});

final relayTelemetryStreamProvider =
    StreamProvider.autoDispose<RelayTelemetrySnapshot>((ref) async* {
      final telemetry = ref.watch(relayTelemetryProvider);
      yield telemetry.snapshot;
      yield* telemetry.stream;
    });

final cachePersistenceProvider = Provider<ICachePersistence>(
  (ref) => createDefaultCachePersistence(),
);

final persistentLocalEventStoreProvider = Provider<IManagedLocalEventStore>((
  ref,
) {
  final config = ref.read(appConfigProvider);
  final store = createDefaultLocalEventStore(
    legacyJsonPersistence: ref.read(cachePersistenceProvider),
    flushDebounce: config.cacheFlushDebounce,
    logger: ref.read(appLoggerProvider),
    keyRing: ref.read(catalogKeyRingProvider),
  );
  ref.onDispose(store.dispose);
  return store;
});

final localEventStoreProvider = Provider<ILocalEventStore>(
  (ref) => ref.watch(persistentLocalEventStoreProvider),
);

final nostrInstanceProvider = Provider<Nostr>((ref) => Nostr.instance);

final nostrEventValidatorProvider = Provider<NostrEventValidator>(
  (ref) => NostrEventValidator(),
);

final nip05VerifierProvider = Provider<Nip05Verifier>(
  (ref) => Nip05Verifier(),
);

final blossomClientProvider = Provider<BlossomClient>(
  (ref) => BlossomClient(),
);

final zapServiceProvider = Provider<ZapService>(
  (ref) => ZapService(validator: ref.read(nostrEventValidatorProvider)),
);

final outboxRouterProvider = Provider<OutboxRouter>((ref) {
  final store = ref.read(localEventStoreProvider);
  final config = ref.read(appConfigProvider);
  return OutboxRouter(store, bootstrapRelays: config.bootstrapRelays);
});

final authServiceProvider = Provider<AuthService>((ref) {
  final nostr = ref.read(nostrInstanceProvider);
  return AuthService(nostr);
});

final nostrDataSourceProvider = Provider<INostrDataSource>((ref) {
  final config = ref.read(appConfigProvider);
  return NostrDataSource(
    nostr: ref.read(nostrInstanceProvider),
    validator: ref.read(nostrEventValidatorProvider),
    defaultRelays: config.bootstrapRelays,
    telemetry: ref.read(relayTelemetryProvider),
    logger: ref.read(appLoggerProvider),
  );
});

final feedRepositoryProvider = Provider<IFeedRepository>((ref) {
  final nostrDataSource = ref.read(nostrDataSourceProvider);
  final localStore = ref.read(localEventStoreProvider);
  return FeedRepository(nostrDataSource, localStore: localStore);
});

final profileRepositoryProvider = Provider<IProfileRepository>((ref) {
  return ProfileRepository(
    nostrDataSource: ref.read(nostrDataSourceProvider),
    localStore: ref.read(localEventStoreProvider),
    nip05Verifier: ref.read(nip05VerifierProvider),
  );
});

final workRepositoryProvider = Provider<IWorkRepository>((ref) {
  final keyRing = ref.read(catalogKeyRingProvider);
  return WorkRepository(
    nostrDataSource: ref.read(nostrDataSourceProvider),
    localStore: ref.read(localEventStoreProvider),
    workMapper: WorkMapper(keyRing: keyRing),
    chapterMapper: ChapterMapper(keyRing: keyRing),
  );
});

final themeStoreRepositoryProvider = Provider<IThemeStoreRepository>((ref) {
  return ThemeStoreRepository(
    ref.read(nostrDataSourceProvider),
    localStore: ref.read(localEventStoreProvider),
  );
});

final libraryRepositoryProvider = Provider<ILibraryRepository>((ref) {
  return LibraryRepository(
    nostrDataSource: ref.read(nostrDataSourceProvider),
    localStore: ref.read(localEventStoreProvider),
  );
});

final interactionRepositoryProvider = Provider<IInteractionRepository>((ref) {
  return InteractionRepository(
    nostrDataSource: ref.read(nostrDataSourceProvider),
  );
});

final nip17DmServiceProvider = Provider<Nip17DmService>((ref) {
  return Nip17DmService(
    nostrDataSource: ref.read(nostrDataSourceProvider),
    validator: ref.read(nostrEventValidatorProvider),
  );
});

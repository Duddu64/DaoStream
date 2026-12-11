import 'package:dart_nostr/dart_nostr.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/cache_persistence_stub.dart';
import 'package:daostream/data/mappers/community_theme_mapper.dart';
import 'package:daostream/domain/entities/community_theme.dart';
import 'package:daostream/domain/entities/user_profile.dart';
import 'package:daostream/domain/repositories/profile_repository.dart';
import 'package:daostream/domain/repositories/theme_store_repository.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/controllers/preferences_controller.dart';
import 'package:daostream/presentation/controllers/theme_controller.dart';
import 'package:daostream/presentation/controllers/theme_store_controller.dart';
import 'package:daostream/presentation/screens/theme_factory_screen.dart';
import 'package:daostream/presentation/theme/app_theme.dart';
import 'package:daostream/presentation/theme/theme_factory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _authorPk =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final _sampleCommunityTheme = CommunityThemeEntity(
  id: 'cyber-jade',
  eventId: '1' * 64,
  coordinate: const AddressableCoordinate(
    kind: NostrKinds.daoStreamTheme,
    pubkey: _authorPk,
    identifier: 'cyber-jade',
  ),
  authorPubKey: _authorPk,
  name: 'Cyber Jade',
  description: 'Verde-jade neon com ícones afiados para leitura noturna.',
  config: const DaoThemeConfig(
    presetId: 'nostr:$_authorPk:cyber-jade',
    mode: AppThemeMode.amoled,
    primaryColorValue: 0xFF10B981,
    secondaryColorValue: 0xFFF59E0B,
    iconPack: DaoIconPack.sharp,
    wallpaperType: WallpaperSourceType.gradient,
    wallpaperValue: 'jade_mist',
    wallpaperDim: 0.48,
    surfaceOpacity: 0.85,
  ),
  tags: const ['amoled', 'jade', 'neon'],
  createdAt: DateTime.utc(2026, 12, 11),
);

class _FakeSigner implements NostrSigner {
  @override
  Future<String> getPublicKey() async => _authorPk;

  @override
  Future<NostrEvent> signEvent({
    required int kind,
    required String content,
    List<List<String>> tags = const [],
    DateTime? createdAt,
  }) async {
    return NostrEvent(
      id: '2' * 64,
      kind: kind,
      content: content,
      sig: '3' * 128,
      pubkey: _authorPk,
      createdAt: createdAt ?? DateTime.utc(2026, 12, 11),
      tags: tags,
    );
  }

  @override
  Future<String> nip44Encrypt(String recipientPubKey, String plaintext) async =>
      plaintext;

  @override
  Future<String> nip44Decrypt(String senderPubKey, String ciphertext) async =>
      ciphertext;
}

class _SignedInAuth extends AuthController {
  @override
  Future<AuthSessionState> build() async => AuthSessionState(
    signer: _FakeSigner(),
    pubKeyHex: _authorPk,
    npub: Nip19Helper.tryEncodeNpub(_authorPk),
    source: SignerSource.localVault,
  );
}

class _FakeProfileRepo implements IProfileRepository {
  @override
  UserProfileEntity? getCachedProfile(String pubkey) => null;

  @override
  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys) =>
      const Stream<UserProfileEntity>.empty();

  @override
  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile) async =>
      profile;
}

class _FakeThemeStoreRepo implements IThemeStoreRepository {
  final List<CommunityThemeEntity> published = <CommunityThemeEntity>[];

  @override
  Stream<CommunityThemeEntity> listenToCommunityThemes({
    int limit = 60,
    List<String>? tags,
  }) => Stream.fromIterable([_sampleCommunityTheme, ...published]);

  @override
  Future<CommunityThemeEntity> publishTheme({
    required NostrSigner signer,
    required String slug,
    required String name,
    required String description,
    required DaoThemeConfig config,
    List<String> tags = const [],
  }) async {
    final entity = CommunityThemeEntity(
      id: slug.toLowerCase().replaceAll(' ', '-'),
      eventId: '9' * 64,
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamTheme,
        pubkey: _authorPk,
        identifier: slug.toLowerCase().replaceAll(' ', '-'),
      ),
      authorPubKey: _authorPk,
      name: name,
      description: description,
      config: config.copyWith(presetId: 'nostr:$_authorPk:$slug'),
      tags: tags,
      createdAt: DateTime.utc(2026, 12, 11, 15),
    );
    published.add(entity);
    return entity;
  }
}

void main() {
  test(
    'CommunityThemeMapper round-trips kind 35004 and strips unsafe file/http wallpaper paths',
    () {
      final mapper = CommunityThemeMapper();

      const unsafeConfig = DaoThemeConfig(
        mode: AppThemeMode.amoled,
        primaryColorValue: 0xFFA855F7,
        secondaryColorValue: 0xFFF59E0B,
        iconPack: DaoIconPack.arcane,
        wallpaperType: WallpaperSourceType.file,
        wallpaperValue: '/etc/passwd',
      );

      final payload = mapper.toEventPayload(
        slug: 'phantom-community',
        name: 'Phantom Community',
        description: 'Tema roxo espectral',
        config: unsafeConfig,
        tags: const ['anime', 'violet'],
      );

      final event = NostrEvent(
        id: 'a' * 64,
        kind: NostrKinds.daoStreamTheme,
        content: payload.content,
        sig: 'b' * 128,
        pubkey: _authorPk,
        createdAt: DateTime.utc(2026, 12, 11),
        tags: payload.tags,
      );

      final parsed = mapper.tryFromNostrEvent(event);
      expect(parsed, isNotNull);
      expect(parsed!.name, 'Phantom Community');
      expect(parsed.config.iconPack, DaoIconPack.arcane);
      expect(parsed.config.primaryColorValue, 0xFFA855F7);
      expect(parsed.config.secondaryColorValue, 0xFFF59E0B);
      // Caminho local de arquivo deve ter sido removido por segurança.
      expect(parsed.config.wallpaperType, WallpaperSourceType.none);
      expect(parsed.config.wallpaperValue, isNull);
    },
  );

  testWidgets(
    'ThemeFactoryScreen Loja Comunidade lists NOSTR themes, applies in 1 tap, and publishes kind 35004',
    (tester) async {
      final storeRepo = _FakeThemeStoreRepo();
      late ProviderContainer container;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cachePersistenceProvider.overrideWithValue(MemoryCachePersistence()),
            appPreferencesPersistenceProvider.overrideWithValue(
              MemoryCachePersistence(),
            ),
            profileRepositoryProvider.overrideWithValue(_FakeProfileRepo()),
            themeStoreRepositoryProvider.overrideWithValue(storeRepo),
            authControllerProvider.overrideWith(_SignedInAuth.new),
            themeStoreInitialTimeoutProvider.overrideWithValue(
              const Duration(milliseconds: 10),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              final cfg = ref.watch(daoThemeConfigProvider);
              return MaterialApp(
                theme: cfg.buildThemeData(brightness: Brightness.dark),
                home: const ThemeFactoryScreen(),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abre a aba Loja Comunidade.
      await tester.tap(find.text('Loja Comunidade'));
      await tester.pumpAndSettle();

      expect(find.text('Cyber Jade'), findsOneWidget);
      expect(find.text('Aplicar tema'), findsOneWidget);

      // Aplica o tema comunitário em 1 toque.
      await tester.tap(find.text('Aplicar tema'));
      await tester.pumpAndSettle();

      final applied = container.read(daoThemeConfigProvider);
      expect(applied.presetId, 'nostr:$_authorPk:cyber-jade');
      expect(applied.iconPack, DaoIconPack.sharp);
      expect(applied.mode, AppThemeMode.amoled);
      expect(find.text('Aplicado'), findsOneWidget);

      // Publica um novo tema comunitário na rede NOSTR.
      await tester.tap(find.text('Publicar'));
      await tester.pumpAndSettle();
      expect(find.text('Publicar tema na Loja NOSTR'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Nome do tema *'),
        'Eclipse Murim',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Descrição (opcional)'),
        'Tema escuro com destaque dourado.',
      );
      await tester.tap(find.text('Publicar na Loja NOSTR'));
      await tester.pumpAndSettle();

      expect(storeRepo.published.length, 1);
      expect(storeRepo.published.first.name, 'Eclipse Murim');
      expect(find.text('Eclipse Murim'), findsOneWidget);
    },
  );
}

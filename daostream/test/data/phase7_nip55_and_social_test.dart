import 'dart:convert';

import 'package:daostream/core/nostr/nostr_event_validator.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/datasources/local_event_store.dart';
import 'package:daostream/data/datasources/nostr_data_source.dart';
import 'package:daostream/data/mappers/follow_list_mapper.dart';
import 'package:daostream/data/services/nip55_android_signer.dart';
import 'package:daostream/domain/entities/follow_list.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/widgets/edit_profile_sheet.dart';
import 'package:daostream/presentation/widgets/relay_manager_sheet.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturingDataSource implements INostrDataSource {
  final List<NostrEvent> published = <NostrEvent>[];

  @override
  Future<void> initRelays({List<String>? relaysUrl}) async {}

  @override
  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters) =>
      const Stream<NostrEvent>.empty();

  @override
  Stream<NostrEvent> subscribeManhuaContent({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
  }) => const Stream<NostrEvent>.empty();

  @override
  Future<NostrEvent> publishEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    required NostrSigner signer,
    DateTime? createdAt,
  }) async {
    final event = await signer.signEvent(
      kind: kind,
      content: content,
      tags: tags,
      createdAt: createdAt,
    );
    published.add(event);
    return event;
  }

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {
    published.add(event);
  }

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) async {}
}

class _TestAuthController extends AuthController {
  final NostrSigner _signer;
  final String _pubkey;

  _TestAuthController(this._signer, this._pubkey);

  @override
  Future<AuthSessionState> build() async => AuthSessionState(
    signer: _signer,
    pubKeyHex: _pubkey,
    npub: Nip19Helper.tryEncodeNpub(_pubkey),
    source: SignerSource.localVault,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Nip55AndroidSigner (Amber MethodChannel)', () {
    const channel = MethodChannel('app.daostream/nip55_test');

    test('handles get_public_key (npub), sign_event, and nip44 encrypt/decrypt', () async {
      final amberKeys = NostrKeyPairs.generate();
      final npub = Nip19Helper.tryEncodeNpub(amberKeys.public)!;
      String? seenPackageOnSign;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'isSignerInstalled') return true;
            if (call.method == 'requestSigner') {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              final type = args['type'] as String;
              if (type == 'get_public_key') {
                return {
                  'result': npub,
                  'package': 'com.greenart7c3.nostrsigner',
                };
              }
              if (type == 'sign_event') {
                seenPackageOnSign = args['package'] as String?;
                final unsigned =
                    jsonDecode(args['payload'] as String) as Map<String, dynamic>;
                final signed = NostrEvent.fromPartialData(
                  kind: unsigned['kind'] as int,
                  content: unsigned['content'] as String,
                  keyPairs: amberKeys,
                  createdAt: DateTime.fromMillisecondsSinceEpoch(
                    (unsigned['created_at'] as int) * 1000,
                    isUtc: true,
                  ),
                  tags: (unsigned['tags'] as List)
                      .map((t) => (t as List).map((e) => e.toString()).toList())
                      .toList(),
                );
                return {'event': jsonEncode(signed.toMap())};
              }
              if (type == 'nip44_encrypt') {
                return {'result': 'enc:${args['payload']}'};
              }
              if (type == 'nip44_decrypt') {
                return {'result': (args['payload'] as String).substring(4)};
              }
            }
            return null;
          });

      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      expect(
        await Nip55AndroidSigner.isAvailable(
          channel: channel,
          enforceAndroidPlatform: false,
        ),
        isTrue,
      );

      final signer = Nip55AndroidSigner(
        channel: channel,
        enforceAndroidPlatform: false,
      );

      final pubkey = await signer.getPublicKey();
      expect(pubkey, amberKeys.public.toLowerCase());

      final signed = await signer.signEvent(
        kind: NostrKinds.shortTextNote,
        content: 'Assinado via Amber NIP-55!',
        tags: const [
          ['t', 'manhua'],
        ],
      );
      expect(seenPackageOnSign, 'com.greenart7c3.nostrsigner');
      expect(NostrEventValidator().isValid(signed), isTrue);

      final encrypted = await signer.nip44Encrypt('a' * 64, 'segredo');
      expect(encrypted, 'enc:segredo');
      expect(await signer.nip44Decrypt('a' * 64, encrypted), 'segredo');
    });
  });

  group('FollowListMapper (NIP-02 kind 3)', () {
    test('round-trips contacts with relay hints and petnames and deduplicates', () {
      final user = NostrKeyPairs.generate();
      final contact1 = '1' * 64;
      final contact2 = '2' * 64;
      final mapper = FollowListMapper();

      final list = FollowListEntity(
        ownerPubKey: user.public.toLowerCase(),
        contacts: [
          FollowContact(
            pubKey: contact1,
            relayHint: 'wss://relay.damus.io',
            petname: 'Autor Favorito',
          ),
          FollowContact(pubKey: contact2),
        ],
        updatedAt: DateTime.utc(2026, 12, 2),
      );

      final event = NostrEvent.fromPartialData(
        kind: NostrKinds.followList,
        content: '',
        keyPairs: user,
        tags: [
          ...mapper.toTags(list),
          ['p', contact1], // duplicado deve ser ignorado
          ['p', 'invalid-key'],
        ],
      );

      final parsed = mapper.tryFromNostrEvent(event);
      expect(parsed, isNotNull);
      expect(parsed!.contacts.length, 2);
      expect(parsed.isFollowing(contact1), isTrue);
      expect(parsed.contacts.first.relayHint, 'wss://relay.damus.io');
      expect(parsed.contacts.first.petname, 'Autor Favorito');
    });
  });

  testWidgets('EditProfileSheet publishes signed kind 0 metadata JSON', (
    tester,
  ) async {
    final bus = _CapturingDataSource();
    final user = NostrKeyPairs.generate();
    final signer = LocalNostrSigner(user);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nostrDataSourceProvider.overrideWithValue(bus),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
          authControllerProvider.overrideWith(
            () => _TestAuthController(signer, user.public.toLowerCase()),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: EditProfileSheet())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nome de exibição'),
      'Mestre Murim',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Endereço Lightning para Zaps (lud16)'),
      'murim@getalby.com',
    );

    final saveBtn = find.text('Salvar perfil');
    await tester.scrollUntilVisible(
      saveBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(saveBtn);
    await tester.pumpAndSettle();

    expect(bus.published.length, 1);
    final event = bus.published.single;
    expect(event.kind, NostrKinds.metadata);
    expect(NostrEventValidator().isValid(event), isTrue);
    final decoded = jsonDecode(event.content!) as Map<String, dynamic>;
    expect(decoded['display_name'], 'Mestre Murim');
    expect(decoded['lud16'], 'murim@getalby.com');
  });

  testWidgets('RelayManagerSheet adds custom wss:// relay and publishes kind 10002', (
    tester,
  ) async {
    final bus = _CapturingDataSource();
    final user = NostrKeyPairs.generate();
    final signer = LocalNostrSigner(user);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          nostrDataSourceProvider.overrideWithValue(bus),
          localEventStoreProvider.overrideWithValue(IndexedLocalEventStore()),
          authControllerProvider.overrideWith(
            () => _TestAuthController(signer, user.public.toLowerCase()),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: RelayManagerSheet())),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'wss://relay.daostream.app');
    await tester.tap(find.byTooltip('Adicionar relay'));
    await tester.pumpAndSettle();

    final publishBtn = find.text('Publicar NIP-65 (kind 10002)');
    await tester.scrollUntilVisible(
      publishBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(publishBtn);
    await tester.pumpAndSettle();

    expect(bus.published.length, 1);
    final event = bus.published.single;
    expect(event.kind, NostrKinds.relayList);
    expect(NostrEventValidator().isValid(event), isTrue);
    expect(
      event.tags!.any((t) => t[0] == 'r' && t[1] == 'wss://relay.daostream.app'),
      isTrue,
    );
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:daostream/core/config/app_config.dart';
import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/providers/network.dart';
import 'package:daostream/data/mappers/blossom_server_list_mapper.dart';
import 'package:daostream/data/services/blossom_client.dart';
import 'package:daostream/data/services/local_file_reader.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/domain/services/nostr_signer.dart';
import 'package:daostream/presentation/controllers/auth_controller.dart';
import 'package:daostream/presentation/widgets/blossom_upload_dialog.dart';
import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TestAuth extends AuthController {
  final NostrSigner _signer;
  final String _pubkey;

  _TestAuth(this._signer, this._pubkey);

  @override
  Future<AuthSessionState> build() async => AuthSessionState(
    signer: _signer,
    pubKeyHex: _pubkey,
    npub: Nip19Helper.tryEncodeNpub(_pubkey),
    source: SignerSource.localVault,
  );
}

void main() {
  group('LocalFileReader & Magic-Byte MIME detection', () {
    test('detects PNG, JPEG, WebP and rejects non-image payloads', () {
      final png = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0,
      ]);
      final jpeg = Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0,
      ]);
      final webp = Uint8List.fromList([
        0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
      ]);
      final plainText = Uint8List.fromList(utf8.encode('not an image file!'));

      expect(detectImageMimeFromBytes(png), 'image/png');
      expect(detectImageMimeFromBytes(jpeg), 'image/jpeg');
      expect(detectImageMimeFromBytes(webp), 'image/webp');
      expect(detectImageMimeFromBytes(plainText), isNull);
    });

    test('reads valid local image file and rejects non-image files on disk', () async {
      final tempDir = await Directory.systemTemp.createTemp('daostream_img_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final validFile = File('${tempDir.path}${Platform.pathSeparator}cover.png');
      await validFile.writeAsBytes([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4, 5, 6,
      ]);
      final loaded = await readLocalImageFile(validFile.path);
      expect(loaded.mimeType, 'image/png');
      expect(loaded.fileName, 'cover.png');

      final fakeFile = File('${tempDir.path}${Platform.pathSeparator}fake.png');
      await fakeFile.writeAsString('this is actually plain text, not a png');
      expect(
        () => readLocalImageFile(fakeFile.path),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('BlossomServerListMapper (BUD-03 kind 10063)', () {
    test('round-trips safe https servers and filters insecure/local URLs', () {
      final user = NostrKeyPairs.generate();
      final mapper = BlossomServerListMapper();

      final tags = mapper.toTags(const [
        'https://blossom.primal.net/',
        'http://insecure.example.com',
        'https://localhost/blossom',
        'https://cdn.satellite.earth',
      ]);

      final event = NostrEvent.fromPartialData(
        kind: NostrKinds.blossomServerList,
        content: '',
        keyPairs: user,
        tags: tags,
      );

      final parsed = mapper.tryFromNostrEvent(event);
      expect(parsed, [
        'https://blossom.primal.net',
        'https://cdn.satellite.earth',
      ]);
    });
  });

  testWidgets('BlossomUploadDialog uploads local PNG and returns verified MediaAsset', (
    tester,
  ) async {
    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9, 8, 7, 6, 5, 4,
    ]);

    final user = NostrKeyPairs.generate();
    final signer = LocalNostrSigner(user);
    final mockBlossom = BlossomClient(
      httpClient: MockClient((req) async {
        final sha = req.headers['X-SHA-256']!;
        return http.Response(
          jsonEncode({'url': 'https://${req.url.host}/$sha.png'}),
          200,
        );
      }),
    );

    MediaAsset? uploadedResult;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(
            AppConfig.fromValues(
              envName: 'dev',
              blossomCsv: 'https://blossom.example.com',
            ),
          ),
          blossomClientProvider.overrideWithValue(mockBlossom),
          authControllerProvider.overrideWith(
            () => _TestAuth(signer, user.public.toLowerCase()),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  uploadedResult = await showDialog<MediaAsset>(
                    context: context,
                    builder: (_) => BlossomUploadDialog(
                      fileReader: (_) async => LocalImagePayload(
                        bytes: pngBytes,
                        mimeType: 'image/png',
                        fileName: 'p1.png',
                      ),
                    ),
                  );
                },
                child: const Text('Abrir upload'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Abrir upload'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '/mock/p1.png');
    await tester.tap(find.text('Enviar via Blossom'));
    await tester.pumpAndSettle();

    expect(uploadedResult, isNotNull);
    expect(uploadedResult!.mimeType, 'image/png');
    expect(uploadedResult!.sha256, isNotNull);
    expect(
      uploadedResult!.url,
      'https://blossom.example.com/${uploadedResult!.sha256}.png',
    );
  });
}

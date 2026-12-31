import 'dart:async';
import 'dart:typed_data';

import 'package:daostream/core/nostr/nostr_kinds.dart';
import 'package:daostream/core/nostr/nostr_parsers.dart';
import 'package:daostream/core/routing/daostream_deep_link.dart';
import 'package:daostream/data/services/device_hardware_service.dart';
import 'package:daostream/domain/entities/chapter.dart';
import 'package:daostream/domain/entities/work.dart';
import 'package:daostream/l10n/l10n.dart';
import 'package:daostream/presentation/screens/reader_screen.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProReaderHardwareSpy implements IDeviceHardwareService {
  final StreamController<VolumeKeyDirection> _vol =
      StreamController<VolumeKeyDirection>.broadcast();

  double initialBrightness = 0.5;
  final List<double?> brightnessCalls = <double?>[];
  final List<ReaderOrientationMode> orientationCalls =
      <ReaderOrientationMode>[];
  final List<({String text, String? subject})> shareCalls = [];
  final List<({String fileName, String mimeType, int length})> galleryCalls =
      [];

  @override
  Stream<VolumeKeyDirection> get volumeKeys => _vol.stream;

  @override
  Future<void> setKeepScreenOn(bool enabled) async {}

  @override
  Future<void> setVolumeKeysNavigation(bool enabled) async {}

  @override
  Future<void> setImmersiveFullscreen(bool immersive) async {}

  @override
  Future<double> getScreenBrightness() async => initialBrightness;

  @override
  Future<void> setScreenBrightness(double? brightness) async {
    brightnessCalls.add(brightness);
  }

  @override
  Future<void> setPreferredOrientation(ReaderOrientationMode mode) async {
    orientationCalls.add(mode);
  }

  @override
  Future<bool> saveImageToGallery({
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  }) async {
    galleryCalls.add((
      fileName: fileName,
      mimeType: mimeType,
      length: bytes.length,
    ));
    return true;
  }

  @override
  Future<bool> shareText({required String text, String? subject}) async {
    shareCalls.add((text: text, subject: subject));
    return true;
  }

  @override
  Future<bool> checkIsOnline() async => true;

  @override
  Future<bool> checkIsOnWifi() async => true;

  @override
  void dispose() {
    _vol.close();
  }
}

void main() {
  const authorHex =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const workCoord = AddressableCoordinate(
    kind: NostrKinds.daoStreamWork,
    pubkey: authorHex,
    identifier: 'omniscient-dao',
  );
  final work = WorkEntity(
    id: 'work-1',
    coordinate: workCoord,
    creatorPubKey: authorHex,
    title: 'Omniscient Dao',
    workType: WorkType.manhwa,
    readingDirection: ReadingDirection.ltr,
    updatedAt: DateTime.utc(2026, 12, 26),
  );
  final chapter1 = ChapterEntity(
    id: 'chap-1',
    coordinate: const AddressableCoordinate(
      kind: NostrKinds.daoStreamChapter,
      pubkey: authorHex,
      identifier: 'omniscient-dao:c1:pt-BR',
    ),
    workCoordinate: workCoord,
    publisherPubKey: authorHex,
    chapterNumberRaw: '1',
    chapterNumber: 1,
    language: 'pt-BR',
    title: 'Início',
    sourceType: ChapterSourceType.creatorOriginal,
    pages: const [
      MediaAsset(url: 'https://blossom.primal.net/p1.jpg'),
      MediaAsset(url: 'https://blossom.primal.net/p2.jpg'),
    ],
    publishedAt: DateTime.utc(2026, 12, 26),
  );

  test('ReaderExtraPreferences round-trips Mobile Pro settings in JSON', () {
    const prefs = ReaderExtraPreferences(
      orientationMode: ReaderOrientationMode.landscape,
      brightnessEdgeGesture: false,
      pullToNextChapter: false,
    );
    final decoded = ReaderExtraPreferences.fromJson(prefs.toJson());
    expect(decoded.orientationMode, ReaderOrientationMode.landscape);
    expect(decoded.brightnessEdgeGesture, isFalse);
    expect(decoded.pullToNextChapter, isFalse);

    // Defaults compatíveis para JSON antigo sem os novos campos
    final legacy = ReaderExtraPreferences.fromJson(const <String, dynamic>{});
    expect(legacy.orientationMode, ReaderOrientationMode.auto);
    expect(legacy.brightnessEdgeGesture, isTrue);
    expect(legacy.pullToNextChapter, isTrue);
  });

  testWidgets(
    'ReaderScreen adjusts brightness on left-edge drag, locks orientation in settings, and restores defaults on dispose',
    (tester) async {
      final spy = _ProReaderHardwareSpy();
      addTearDown(spy.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [deviceHardwareServiceProvider.overrideWithValue(spy)],
          child: MaterialApp(
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ReaderScreen(
              work: work,
              chapter: chapter1,
              allChapters: [chapter1],
            ),
          ),
        ),
      );
      await tester.pump();

      // 1) Arrastar para cima na borda esquerda aumenta o brilho e exibe HUD
      final edgeFinder = find.byKey(
        const ValueKey<String>('reader_brightness_edge'),
      );
      expect(edgeFinder, findsOneWidget);
      await tester.drag(edgeFinder, const Offset(0, -120));
      await tester.pump();

      expect(spy.brightnessCalls, isNotEmpty);
      expect(spy.brightnessCalls.last, greaterThan(0.5));
      expect(find.textContaining('%'), findsOneWidget);

      // Avança o timer de ocultar o HUD de brilho (900ms)
      await tester.pump(const Duration(seconds: 1));

      // 2) Abrir configurações do leitor e travar orientação em Paisagem
      await tester.tap(find.byTooltip('Configurações do leitor'));
      await tester.pumpAndSettle();

      final landscapeChip = find.text('Paisagem');
      await tester.ensureVisible(landscapeChip);
      await tester.tap(landscapeChip);
      await tester.pumpAndSettle();

      expect(spy.orientationCalls, contains(ReaderOrientationMode.landscape));

      // Fecha a folha de configurações
      Navigator.of(tester.element(landscapeChip)).pop();
      await tester.pumpAndSettle();

      // 3) Desmontar ReaderScreen restaura brilho (null) e orientação (auto)
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      expect(spy.brightnessCalls.last, isNull);
      expect(spy.orientationCalls.last, ReaderOrientationMode.auto);
    },
  );

  testWidgets(
    'Long pressing a reader page opens page actions sheet and shares work deep link',
    (tester) async {
      final spy = _ProReaderHardwareSpy();
      addTearDown(spy.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [deviceHardwareServiceProvider.overrideWithValue(spy)],
          child: MaterialApp(
            locale: const Locale('pt'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ReaderScreen(
              work: work,
              chapter: chapter1,
              allChapters: [chapter1],
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.longPressAt(const Offset(400, 300));
      await tester.pumpAndSettle();

      expect(find.text('Salvar página na galeria'), findsOneWidget);
      expect(find.text('Compartilhar página'), findsOneWidget);

      await tester.tap(find.text('Compartilhar página'));
      await tester.pumpAndSettle();

      expect(spy.shareCalls, hasLength(1));
      expect(
        spy.shareCalls.first.text,
        contains(DaoStreamDeepLink.buildWorkUri(workCoord)),
      );
      expect(
        spy.shareCalls.first.text,
        contains('https://blossom.primal.net/p1.jpg'),
      );
    },
  );
}

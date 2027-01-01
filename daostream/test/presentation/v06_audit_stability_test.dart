import 'dart:typed_data';

import 'package:daostream/data/services/device_hardware_service.dart';
import 'package:daostream/presentation/screens/theme_factory_screen.dart';
import 'package:daostream/presentation/theme/reader_settings.dart';
import 'package:daostream/presentation/widgets/offline_status_banner.dart';
import 'package:daostream/presentation/widgets/qr_code_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHardwareService implements IDeviceHardwareService {
  bool online = true;
  int probeCalls = 0;

  @override
  Future<bool> checkIsOnline() async {
    probeCalls++;
    return online;
  }

  @override
  Future<bool> checkIsOnWifi() async => true;

  @override
  void dispose() {}

  @override
  Future<double> getScreenBrightness() async => 0.5;

  @override
  Future<bool> saveImageToGallery({
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  }) async => true;

  @override
  Future<void> setImmersiveFullscreen(bool immersive) async {}

  @override
  Future<void> setKeepScreenOn(bool enabled) async {}

  @override
  Future<void> setPreferredOrientation(ReaderOrientationMode mode) async {}

  @override
  Future<void> setScreenBrightness(double? brightness) async {}

  @override
  Future<void> setVolumeKeysNavigation(bool enabled) async {}

  @override
  Future<bool> shareText({required String text, String? subject}) async =>
      false;

  @override
  Stream<VolumeKeyDirection> get volumeKeys =>
      const Stream<VolumeKeyDirection>.empty();
}

void main() {
  group('R1 — Dialog & BottomSheet TextEditingController lifecycle', () {
    testWidgets('ThemeFactory custom HEX dialog closes cleanly without dispose assertion', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ThemeFactoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Testa Importar tema (JSON) direto da AppBar
      await tester.tap(find.byTooltip('Importar tema (JSON)'));
      await tester.pumpAndSettle();
      expect(find.text('Importar tema (JSON)'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('Importar tema (JSON)'), findsNothing);

      // Rola o ListView vertical do ThemeFactoryScreen até o botão #HEX da cor primária
      final verticalScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await tester.scrollUntilVisible(
        find.text('Cor primária'),
        250,
        scrollable: verticalScrollable.first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('#HEX').first);
      await tester.pumpAndSettle();

      expect(find.text('Cor primária personalizada'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '#FF5500');
      await tester.tap(find.text('Aplicar'));
      await tester.pumpAndSettle();

      expect(find.text('Cor primária personalizada'), findsNothing);
    });

    testWidgets('showOpenDeepLinkSheet opens and closes cleanly without leaking controller', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => FilledButton(
                  onPressed: () => showOpenDeepLinkSheet(context, ref),
                  child: const Text('Abrir Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir Sheet'));
      await tester.pumpAndSettle();
      expect(find.text('Abrir link ou código NOSTR'), findsOneWidget);

      // Fecha a bottom sheet deslizando / voltando sem erro de dispose
      Navigator.of(tester.element(find.text('Abrir link ou código NOSTR')))
          .pop();
      await tester.pumpAndSettle();
      expect(find.text('Abrir link ou código NOSTR'), findsNothing);
    });
  });

  group('R3 — DeviceOfflineNotifier lifecycle battery optimization', () {
    test('pauses polling timer when backgrounded and probes immediately on resume', () async {
      final fakeHw = _FakeHardwareService()..online = true;
      final container = ProviderContainer(
        overrides: [deviceHardwareServiceProvider.overrideWithValue(fakeHw)],
      );
      addTearDown(container.dispose);

      final sub = container.listen(deviceOfflineProvider, (_, _) {});
      addTearDown(sub.close);

      final notifier = container.read(deviceOfflineProvider.notifier);

      // Simula retorno ao primeiro plano -> inicia polling e sonda conectividade
      fakeHw.online = false;
      notifier.handleLifecycleChange(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);

      expect(notifier.isPollingActive, isTrue);
      expect(fakeHw.probeCalls, greaterThanOrEqualTo(1));
      expect(container.read(deviceOfflineProvider), isTrue);

      // Simula ida para segundo plano -> pausa timer imediatamente
      notifier.handleLifecycleChange(AppLifecycleState.paused);
      expect(notifier.isPollingActive, isFalse);

      // Volta ao primeiro plano já online -> revalida e retoma polling
      fakeHw.online = true;
      notifier.handleLifecycleChange(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);

      expect(notifier.isPollingActive, isTrue);
      expect(container.read(deviceOfflineProvider), isFalse);
    });
  });
}

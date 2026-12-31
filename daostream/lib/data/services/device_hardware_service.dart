import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/theme/reader_settings.dart';

enum VolumeKeyDirection { up, down }

/// Contrato de integração com recursos físicos do celular no Leitor e nos Clipes:
/// - Modo tela cheia imersiva (`SystemUiMode.immersiveSticky` / `edgeToEdge`);
/// - Manter a tela ligada (`FLAG_KEEP_SCREEN_ON` no Android);
/// - Navegação pelos botões físicos de Volume (+/-) no Android.
abstract interface class IDeviceHardwareService {
  Stream<VolumeKeyDirection> get volumeKeys;

  Future<void> setKeepScreenOn(bool enabled);

  Future<void> setVolumeKeysNavigation(bool enabled);

  Future<void> setImmersiveFullscreen(bool immersive);

  /// Lê o brilho atual da tela (0.02 a 1.0) no Android.
  Future<double> getScreenBrightness();

  /// Define o brilho da janela no Android (`null` restaura o brilho do sistema).
  Future<void> setScreenBrightness(double? brightness);

  /// Trava ou libera a orientação da tela (`auto` libera todas).
  Future<void> setPreferredOrientation(ReaderOrientationMode mode);

  /// Salva uma imagem (ex.: página de capítulo) na galeria (`Pictures/DaoStream`)
  /// no Android via MediaStore. Retorna `true` se gravada com sucesso.
  Future<bool> saveImageToGallery({
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  });

  /// Abre o menu de compartilhamento nativo do Android (`Intent.ACTION_SEND`).
  /// Retorna `true` se o chooser nativo foi aberto, ou `false` caso tenha usado
  /// fallback de área de transferência (Windows/Web/Linux).
  Future<bool> shareText({required String text, String? subject});

  /// Verifica se o dispositivo possui conectividade de rede ativa.
  Future<bool> checkIsOnline();

  /// Verifica se o dispositivo está conectado via Wi-Fi (para auto-download).
  Future<bool> checkIsOnWifi();

  void dispose();
}

class DeviceHardwareService implements IDeviceHardwareService {
  static const MethodChannel _channel = MethodChannel('app.daostream/device');

  final StreamController<VolumeKeyDirection> _volumeController =
      StreamController<VolumeKeyDirection>.broadcast();
  bool _handlerRegistered = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _ensureMethodCallHandler() {
    if (_handlerRegistered || !_isAndroid) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onVolumeKey') {
        final dir = call.arguments;
        if (dir == 'down') {
          _volumeController.add(VolumeKeyDirection.down);
        } else if (dir == 'up') {
          _volumeController.add(VolumeKeyDirection.up);
        }
      }
    });
  }

  @override
  Stream<VolumeKeyDirection> get volumeKeys {
    _ensureMethodCallHandler();
    return _volumeController.stream;
  }

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('setKeepScreenOn', <String, dynamic>{
        'enabled': enabled,
      });
    } catch (_) {
      // Ignorado com segurança em testes / plataformas sem canal nativo.
    }
  }

  @override
  Future<void> setVolumeKeysNavigation(bool enabled) async {
    if (!_isAndroid) return;
    _ensureMethodCallHandler();
    try {
      await _channel.invokeMethod<bool>(
        'setVolumeKeysNavigation',
        <String, dynamic>{'enabled': enabled},
      );
    } catch (_) {
      // Ignorado com segurança em testes / plataformas sem canal nativo.
    }
  }

  @override
  Future<void> setImmersiveFullscreen(bool immersive) async {
    if (!_isMobile) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(
        immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } catch (_) {
      // Ignorado com segurança em ambientes de teste headless.
    }
  }

  @override
  Future<double> getScreenBrightness() async {
    if (!_isAndroid) return 0.5;
    try {
      final value = await _channel.invokeMethod<double>('getScreenBrightness');
      return (value ?? 0.5).clamp(0.02, 1.0);
    } catch (_) {
      return 0.5;
    }
  }

  @override
  Future<void> setScreenBrightness(double? brightness) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>(
        'setScreenBrightness',
        <String, dynamic>{
          'value': brightness?.clamp(0.02, 1.0),
        },
      );
    } catch (_) {
      // Ignorado com segurança em testes / plataformas sem canal nativo.
    }
  }

  @override
  Future<void> setPreferredOrientation(ReaderOrientationMode mode) async {
    if (!_isMobile) return;
    try {
      final orientations = switch (mode) {
        ReaderOrientationMode.auto => const <DeviceOrientation>[],
        ReaderOrientationMode.portrait => const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
        ReaderOrientationMode.landscape => const <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      };
      await SystemChrome.setPreferredOrientations(orientations);
    } catch (_) {
      // Ignorado com segurança em ambientes headless.
    }
  }

  @override
  Future<bool> saveImageToGallery({
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  }) async {
    if (!_isAndroid || bytes.isEmpty) return false;
    try {
      final saved = await _channel.invokeMethod<bool>(
        'saveImageToGallery',
        <String, dynamic>{
          'bytes': bytes,
          'fileName': fileName,
          'mimeType': mimeType,
        },
      );
      return saved == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> shareText({required String text, String? subject}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (_isAndroid) {
      try {
        final opened = await _channel.invokeMethod<bool>(
          'shareText',
          <String, dynamic>{
            'text': trimmed,
            if (subject != null && subject.trim().isNotEmpty)
              'subject': subject.trim(),
          },
        );
        if (opened == true) return true;
      } catch (_) {
        // Fallback seguro para área de transferência caso falhe.
      }
    }
    await Clipboard.setData(ClipboardData(text: trimmed));
    return false;
  }

  @override
  Future<bool> checkIsOnline() async {
    if (!_isAndroid) return true;
    try {
      final result = await _channel.invokeMethod<bool>('isOnline');
      return result ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<bool> checkIsOnWifi() async {
    if (!_isAndroid) return true;
    try {
      final result = await _channel.invokeMethod<bool>('isOnWifi');
      return result ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  void dispose() {
    if (_handlerRegistered) {
      _channel.setMethodCallHandler(null);
      _handlerRegistered = false;
    }
    _volumeController.close();
  }
}

final deviceHardwareServiceProvider = Provider<IDeviceHardwareService>((ref) {
  final service = DeviceHardwareService();
  ref.onDispose(service.dispose);
  return service;
});

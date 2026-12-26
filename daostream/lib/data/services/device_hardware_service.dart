import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

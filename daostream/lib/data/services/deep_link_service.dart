import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Contrato de recebimento de Deep Links nativos (`daostream://` e `nostr:`).
abstract interface class IDeepLinkService {
  /// Stream de links recebidos enquanto o app já está aberto (*warm start*).
  Stream<String> get links;

  /// Retorna o link inicial que abriu o aplicativo (*cold start*), se houver.
  /// Deve ser consumido uma única vez no startup.
  Future<String?> getInitialLink();

  void dispose();
}

class DeepLinkService implements IDeepLinkService {
  static const MethodChannel _channel = MethodChannel('app.daostream/deeplink');

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  bool _handlerRegistered = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void _ensureHandler() {
    if (_handlerRegistered || !_isAndroid) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink') {
        final raw = call.arguments;
        if (raw is String && raw.trim().isNotEmpty && !_controller.isClosed) {
          _controller.add(raw.trim());
        }
      }
    });
  }

  @override
  Stream<String> get links {
    _ensureHandler();
    return _controller.stream;
  }

  @override
  Future<String?> getInitialLink() async {
    if (!_isAndroid) return null;
    _ensureHandler();
    try {
      final raw = await _channel.invokeMethod<String>('getInitialLink');
      if (raw == null || raw.trim().isEmpty) return null;
      return raw.trim();
    } catch (_) {
      // Seguro em testes headless e plataformas sem canal nativo.
      return null;
    }
  }

  @override
  void dispose() {
    if (_handlerRegistered) {
      _channel.setMethodCallHandler(null);
      _handlerRegistered = false;
    }
    _controller.close();
  }
}

final deepLinkServiceProvider = Provider<IDeepLinkService>((ref) {
  final service = DeepLinkService();
  ref.onDispose(service.dispose);
  return service;
});

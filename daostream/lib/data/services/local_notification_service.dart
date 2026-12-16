import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Contrato de notificações locais para novos capítulos da biblioteca.
abstract interface class ILocalNotificationService {
  bool get isSupported;

  Future<bool> requestPermission();

  Future<bool> showChapterUpdateNotification({
    required int id,
    required String title,
    required String body,
    String? workCoordinate,
  });
}

/// Implementação leve baseada em `MethodChannel('app.daostream/notifications')`
/// no Android (`NotificationManager` nativo em `MainActivity.kt`), sem dependências
/// pesadas no APK e com fallback seguro no Web/Desktop/Testes.
class PlatformLocalNotificationService implements ILocalNotificationService {
  static const MethodChannel _channel = MethodChannel(
    'app.daostream/notifications',
  );

  @override
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> showChapterUpdateNotification({
    required int id,
    required String title,
    required String body,
    String? workCoordinate,
  }) async {
    if (!isSupported) return false;
    try {
      final shown = await _channel.invokeMethod<bool>(
        'showChapterNotification',
        <String, dynamic>{
          'id': id,
          'title': title,
          'body': body,
          'workCoordinate': ?workCoordinate,
        },
      );
      return shown == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

final localNotificationServiceProvider = Provider<ILocalNotificationService>(
  (ref) => PlatformLocalNotificationService(),
);

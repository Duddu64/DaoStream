import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/nostr/nostr_parsers.dart';

typedef SafeUrlLauncherFn = Future<bool> Function(String rawUrl);

/// Abre uma URL externa no navegador/app padrão somente após validar que
/// é um link `https://` público seguro (bloqueando `javascript:`, `file:`,
/// `http:` e IPs privados/localhost).
Future<bool> launchSafeExternalUrl(String rawUrl) async {
  final safeUrl = NostrUrlValidator.sanitizeHttpsUrl(rawUrl);
  if (safeUrl == null) return false;
  final uri = Uri.tryParse(safeUrl);
  if (uri == null) return false;
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

final safeUrlLauncherProvider = Provider<SafeUrlLauncherFn>(
  (ref) => launchSafeExternalUrl,
);

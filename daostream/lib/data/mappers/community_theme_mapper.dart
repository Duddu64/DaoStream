import 'dart:convert';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/community_theme.dart';
import '../../presentation/theme/theme_factory.dart';

/// Mapper bidirecional para temas comunitários da **Theme Factory**
/// (`kind: 35004` — `daostream.theme.v1`).
///
/// Segurança:
/// - Rejeita qualquer `WallpaperSourceType.file` vindo da rede (caminhos locais
///   nunca são confiáveis de eventos remotos);
/// - Valida URLs de imagem com [NostrUrlValidator.sanitizeHttpsUrl];
/// - Permite `WallpaperSourceType.asset` apenas para assets oficiais embutidos.
class CommunityThemeMapper {
  static const Set<String> _allowedBundledAssets = <String>{
    DaoThemePresets.phantomGengarAsset,
  };

  CommunityThemeEntity? tryFromNostrEvent(NostrEvent event) {
    final eventId = event.id;
    final createdAt = event.createdAt;
    if (eventId == null ||
        createdAt == null ||
        event.kind != NostrKinds.daoStreamTheme ||
        !isValidHex64(eventId) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    var dTag = '';
    var schema = '';
    var name = '';
    var description = '';
    final freeTags = <String>[];
    final seenTags = <String>{};

    for (final tag in event.tags ?? const <List<String>>[]) {
      if (tag.isEmpty) continue;
      final key = tag[0];
      final val = tag.length > 1 ? tag[1].trim() : '';
      switch (key) {
        case 'd':
          if (val.isNotEmpty) dTag = val;
          break;
        case 'schema':
          schema = val;
          break;
        case 'title':
        case 'name':
          if (name.isEmpty && val.isNotEmpty) name = val;
          break;
        case 'summary':
        case 'description':
          if (description.isEmpty && val.isNotEmpty) description = val;
          break;
        case 't':
          final normalized = val.toLowerCase();
          if (normalized.isNotEmpty &&
              normalized != 'daostream-theme' &&
              seenTags.add(normalized)) {
            freeTags.add(normalized);
          }
          break;
      }
    }

    if (dTag.isEmpty || schema != DaoStreamSchemas.themeV1) return null;

    final rawContent = (event.content ?? '').trim();
    if (rawContent.isEmpty) return null;

    DaoThemeConfig? parsedConfig;
    try {
      final decoded = jsonDecode(rawContent);
      if (decoded is Map<String, dynamic>) {
        final cfgMap = decoded['config'] is Map<String, dynamic>
            ? decoded['config'] as Map<String, dynamic>
            : decoded;
        parsedConfig = DaoThemeConfig.fromJson(cfgMap);
        if (name.isEmpty && decoded['name'] is String) {
          name = (decoded['name'] as String).trim();
        }
        if (description.isEmpty && decoded['description'] is String) {
          description = (decoded['description'] as String).trim();
        }
      }
    } catch (_) {
      return null;
    }

    if (parsedConfig == null) return null;
    final sanitizedConfig = _sanitizeRemoteConfig(
      parsedConfig,
      presetId: 'nostr:${event.pubkey.toLowerCase()}:$dTag',
    );

    final pubkey = event.pubkey.toLowerCase();
    return CommunityThemeEntity(
      id: dTag,
      eventId: eventId.toLowerCase(),
      coordinate: AddressableCoordinate(
        kind: NostrKinds.daoStreamTheme,
        pubkey: pubkey,
        identifier: dTag,
      ),
      authorPubKey: pubkey,
      name: name.isEmpty ? dTag : name,
      description: description,
      config: sanitizedConfig,
      tags: List<String>.unmodifiable(freeTags),
      createdAt: createdAt.toUtc(),
    );
  }

  /// Sanitiza um [DaoThemeConfig] recebido da rede para bloquear caminhos de
  /// arquivo locais arbitrários ou URLs inseguras.
  DaoThemeConfig _sanitizeRemoteConfig(
    DaoThemeConfig raw, {
    required String presetId,
  }) {
    switch (raw.wallpaperType) {
      case WallpaperSourceType.none:
        return raw.copyWith(presetId: presetId, clearWallpaperValue: true);
      case WallpaperSourceType.gradient:
        final preset = DaoWallpaperGradients.byId(raw.wallpaperValue);
        if (preset == null) {
          return raw.copyWith(
            presetId: presetId,
            wallpaperType: WallpaperSourceType.none,
            clearWallpaperValue: true,
          );
        }
        return raw.copyWith(presetId: presetId, wallpaperValue: preset.id);
      case WallpaperSourceType.asset:
        if (raw.wallpaperValue != null &&
            _allowedBundledAssets.contains(raw.wallpaperValue)) {
          return raw.copyWith(presetId: presetId);
        }
        return raw.copyWith(
          presetId: presetId,
          wallpaperType: WallpaperSourceType.none,
          clearWallpaperValue: true,
        );
      case WallpaperSourceType.network:
        final safe = NostrUrlValidator.sanitizeHttpsUrl(raw.wallpaperValue);
        if (safe == null) {
          return raw.copyWith(
            presetId: presetId,
            wallpaperType: WallpaperSourceType.none,
            clearWallpaperValue: true,
          );
        }
        return raw.copyWith(presetId: presetId, wallpaperValue: safe);
      case WallpaperSourceType.file:
        // Nunca aceita paths locais de terceiros via NOSTR.
        return raw.copyWith(
          presetId: presetId,
          wallpaperType: WallpaperSourceType.none,
          clearWallpaperValue: true,
        );
    }
  }

  /// Gera `content` JSON e tags canônicas `daostream.theme.v1` com `alt` (NIP-31).
  ({String content, List<List<String>> tags}) toEventPayload({
    required String slug,
    required String name,
    required String description,
    required DaoThemeConfig config,
    List<String> tags = const [],
  }) {
    final sanitized = _sanitizeRemoteConfig(config, presetId: slug);
    final payload = jsonEncode(<String, dynamic>{
      'v': 1,
      'name': name.trim(),
      'description': description.trim(),
      'config': sanitized.toJson(),
    });

    final eventTags = <List<String>>[
      ['d', slug],
      ['schema', DaoStreamSchemas.themeV1],
      ['title', name.trim()],
      if (description.trim().isNotEmpty) ['summary', description.trim()],
      ['mode', sanitized.mode.name],
      ['icon-pack', sanitized.iconPack.name],
      ['primary', _colorHex(sanitized.primaryColor.toARGB32())],
      ['secondary', _colorHex(sanitized.secondaryColor.toARGB32())],
      if (sanitized.wallpaperType == WallpaperSourceType.network &&
          sanitized.wallpaperValue != null)
        ['image', sanitized.wallpaperValue!],
      ['t', 'daostream-theme'],
      ['t', sanitized.mode.name],
      if (sanitized.hasWallpaper) ['t', 'wallpaper'],
      for (final rawTag in tags)
        if (rawTag.trim().isNotEmpty)
          ['t', rawTag.trim().toLowerCase().replaceAll('#', '')],
      [
        'alt',
        'Tema DaoStream Theme Factory: ${name.trim()} (${sanitized.mode.label} • ${sanitized.iconPack.label})',
      ],
    ];

    return (content: payload, tags: eventTags);
  }

  String _colorHex(int argb) =>
      '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

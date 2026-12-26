import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/mappers/post_mapper.dart';
import '../../data/mappers/video_post_mapper.dart';
import '../../data/mappers/work_mapper.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/video_post.dart';
import '../../domain/entities/work.dart';
import '../controllers/catalog_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/video_feed_controller.dart';
import '../screens/post_thread_screen.dart';
import '../screens/reels_screen.dart';
import '../screens/user_profile_screen.dart';
import '../screens/work_detail_screen.dart';

/// Resolve e navega para um link `daostream://`, `nostr:` ou entidade NIP-19.
/// Retorna `true` se o destino foi aberto com sucesso.
Future<bool> handleDaoStreamDeepLink(
  BuildContext context,
  WidgetRef ref,
  String rawInput, {
  bool showFeedbackOnError = true,
}) async {
  final link = DaoStreamDeepLink.tryParse(rawInput);
  if (link == null) {
    if (showFeedbackOnError && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Link ou código NOSTR não reconhecido pelo DaoStream.'),
        ),
      );
    }
    return false;
  }

  switch (link.type) {
    case DaoStreamDeepLinkType.profile:
      final pubkey = link.pubKeyHex;
      if (pubkey == null || !context.mounted) return false;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => UserProfileScreen(pubKeyHex: pubkey),
        ),
      );
      return true;

    case DaoStreamDeepLinkType.work:
      final coord = link.workCoordinate;
      if (coord == null) return false;
      return _openWorkByCoordinate(
        context,
        ref,
        coord,
        showFeedbackOnError: showFeedbackOnError,
      );

    case DaoStreamDeepLinkType.post:
      final eventId = link.eventIdHex;
      if (eventId == null) return false;
      return _openPostOrClipById(
        context,
        ref,
        eventId,
        preferClip: false,
        showFeedbackOnError: showFeedbackOnError,
      );

    case DaoStreamDeepLinkType.clip:
      final eventId = link.eventIdHex;
      if (eventId == null) return false;
      return _openPostOrClipById(
        context,
        ref,
        eventId,
        preferClip: true,
        showFeedbackOnError: showFeedbackOnError,
      );
  }
}

Future<bool> _openWorkByCoordinate(
  BuildContext context,
  WidgetRef ref,
  AddressableCoordinate coord, {
  required bool showFeedbackOnError,
}) async {
  WorkEntity? work = _findWorkInMemory(ref, coord);

  if (work == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Buscando obra nos relays...'),
          duration: Duration(seconds: 2),
        ),
      );
    }
    work = await _fetchWorkFromRelays(ref, coord);
  }

  if (!context.mounted) return false;
  if (work == null) {
    if (showFeedbackOnError) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Obra não encontrada nos relays conectados.'),
        ),
      );
    }
    return false;
  }

  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => WorkDetailScreen(work: work!)),
  );
  return true;
}

WorkEntity? _findWorkInMemory(WidgetRef ref, AddressableCoordinate coord) {
  final store = ref.read(localEventStoreProvider);
  final fromStore = store.getWork(coord);
  if (fromStore != null) return fromStore;

  final fromLibrary = ref
      .read(libraryControllerProvider)
      .findWorkByCoordinate(coord);
  if (fromLibrary != null) return fromLibrary;

  final catalogList = ref.read(catalogWorksProvider).value;
  if (catalogList != null) {
    for (final w in catalogList) {
      if (w.coordinate == coord) return w;
    }
  }
  return null;
}

Future<WorkEntity?> _fetchWorkFromRelays(
  WidgetRef ref,
  AddressableCoordinate coord,
) async {
  try {
    final dataSource = ref.read(nostrDataSourceProvider);
    await dataSource.initRelays();
    final mapper = WorkMapper(keyRing: ref.read(catalogKeyRingProvider));
    final store = ref.read(localEventStoreProvider);

    final stream = dataSource
        .subscribeFilters([
          NostrFilter(
            kinds: [coord.kind],
            authors: [coord.pubkey],
            additionalFilters: <String, dynamic>{
              '#d': [coord.identifier],
            },
            limit: 1,
          ),
        ])
        .timeout(const Duration(seconds: 4));

    await for (final event in stream) {
      store.upsertEvent(event);
      final parsed = mapper.tryFromNostrEvent(event);
      if (parsed != null) return parsed;
    }
  } catch (e) {
    ref.read(appLoggerProvider).warning(
      'DeepLink',
      'Falha ao buscar obra via deep link (${coord.toTagValue()})',
      error: e,
    );
  }
  return null;
}

Future<bool> _openPostOrClipById(
  BuildContext context,
  WidgetRef ref,
  String eventId, {
  required bool preferClip,
  required bool showFeedbackOnError,
}) async {
  final normId = eventId.trim().toLowerCase();

  // 1) Cache em memória (Clipes)
  final cachedVideos = ref.read(videoFeedProvider).value;
  if (cachedVideos != null) {
    for (final video in cachedVideos) {
      if (video.id.toLowerCase() == normId) {
        if (!context.mounted) return false;
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ReelsScreen(initialVideoId: video.id),
          ),
        );
        return true;
      }
    }
  }

  // 2) Cache em memória (Posts)
  if (!preferClip) {
    final cachedPosts = ref.read(manhuaFeedProvider).value;
    if (cachedPosts != null) {
      for (final post in cachedPosts) {
        if (post.id.toLowerCase() == normId) {
          if (!context.mounted) return false;
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PostThreadScreen(rootPost: post),
            ),
          );
          return true;
        }
      }
    }
  }

  // 3) Busca rápida nos relays por `ids: [normId]`
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          preferClip
              ? 'Buscando clipe nos relays...'
              : 'Buscando publicação nos relays...',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  final event = await _fetchEventById(ref, normId);
  if (!context.mounted) return false;

  if (event == null) {
    if (showFeedbackOnError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            preferClip
                ? 'Clipe não encontrado nos relays conectados.'
                : 'Publicação não encontrada nos relays conectados.',
          ),
        ),
      );
    }
    return false;
  }

  if (event.kind == NostrKinds.video || event.kind == NostrKinds.shortVideo) {
    final VideoPostEntity? video = VideoPostMapper().tryFromNostrEvent(event);
    if (video != null) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReelsScreen(
            initialVideoId: video.id,
            overrideVideos: <VideoPostEntity>[video],
          ),
        ),
      );
      return true;
    }
  }

  final PostEntity? post = PostMapper().tryFromNostrEvent(event);
  if (post != null) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PostThreadScreen(rootPost: post)),
    );
    return true;
  }

  if (showFeedbackOnError) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Conteúdo incompatível com este formato no DaoStream.'),
      ),
    );
  }
  return false;
}

Future<NostrEvent?> _fetchEventById(WidgetRef ref, String eventId) async {
  try {
    final dataSource = ref.read(nostrDataSourceProvider);
    await dataSource.initRelays();
    final stream = dataSource
        .subscribeFilters([
          NostrFilter(ids: [eventId], limit: 1),
        ])
        .timeout(const Duration(seconds: 4));

    await for (final event in stream) {
      if (event.id?.toLowerCase() == eventId) {
        return event;
      }
    }
  } catch (e) {
    ref.read(appLoggerProvider).warning(
      'DeepLink',
      'Falha ao buscar evento $eventId via deep link',
      error: e,
    );
  }
  return null;
}

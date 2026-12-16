import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/mappers/interaction_mapper.dart';
import '../../domain/entities/app_notification.dart';
import '../../domain/entities/interaction.dart';
import 'auth_controller.dart';
import 'chapter_updates_controller.dart';
import 'feed_controller.dart';

/// Converte um [NostrEvent] endereçado ao usuário (`#p`) em [AppNotificationEntity],
/// descartando eventos próprios, inválidos ou recibos Zap malformados.
AppNotificationEntity? parseNotificationFromEvent({
  required NostrEvent event,
  required String currentUserPubKey,
  InteractionMapper? interactionMapper,
}) {
  final id = event.id?.toLowerCase();
  final kind = event.kind;
  final createdAt = event.createdAt?.toUtc();
  if (id == null ||
      kind == null ||
      createdAt == null ||
      !isValidHex64(id) ||
      !isValidHex64(event.pubkey)) {
    return null;
  }

  final myPk = currentUserPubKey.toLowerCase();
  final mapper = interactionMapper ?? InteractionMapper();

  if (kind == NostrKinds.reaction ||
      kind == NostrKinds.repost ||
      kind == NostrKinds.genericRepost ||
      kind == NostrKinds.zapReceipt) {
    final parsed = mapper.tryFromNostrEvent(event);
    if (parsed == null) return null;
    if (parsed.senderPubKey.toLowerCase() == myPk) return null;

    final type = switch (parsed.type) {
      InteractionType.like => NotificationType.reaction,
      InteractionType.repost => NotificationType.repost,
      InteractionType.zap => NotificationType.zap,
    };

    return AppNotificationEntity(
      id: parsed.eventId,
      type: type,
      actorPubKey: parsed.senderPubKey,
      content: parsed.content,
      targetEventId: parsed.targetEventId,
      targetCoordinate: parsed.targetCoordinate,
      zapAmountSats: parsed.zapAmountSats,
      createdAt: parsed.createdAt,
    );
  }

  if (event.pubkey.toLowerCase() == myPk) return null;

  final tags = event.tags ?? const <List<String>>[];
  AddressableCoordinate? targetCoord;
  for (final tag in tags) {
    if (tag.length < 2) continue;
    if (tag[0] == 'a' || tag[0] == 'A') {
      final parsed = AddressableCoordinate.tryParse(tag[1]);
      if (parsed != null) {
        targetCoord = parsed;
        break;
      }
    }
  }

  if (kind == NostrKinds.comment) {
    return AppNotificationEntity(
      id: id,
      type: NotificationType.reply,
      actorPubKey: event.pubkey.toLowerCase(),
      content: (event.content ?? '').trim(),
      targetCoordinate: targetCoord,
      createdAt: createdAt,
    );
  }

  if (kind == NostrKinds.shortTextNote) {
    final refs = Nip10ReplyRefs.parse(tags);
    final isReply = refs.rootEventId != null || refs.replyToEventId != null;
    return AppNotificationEntity(
      id: id,
      type: isReply ? NotificationType.reply : NotificationType.mention,
      actorPubKey: event.pubkey.toLowerCase(),
      content: (event.content ?? '').trim(),
      targetEventId: refs.replyToEventId ?? refs.rootEventId,
      targetCoordinate: targetCoord,
      createdAt: createdAt,
    );
  }

  return null;
}

class NotificationsLastSeenNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void markAllSeen([DateTime? timestamp]) {
    state = (timestamp ?? DateTime.now()).toUtc();
  }
}

final notificationsLastSeenProvider =
    NotifierProvider<NotificationsLastSeenNotifier, DateTime?>(
      NotificationsLastSeenNotifier.new,
    );

/// Stream ao vivo da Central de Notificações (respostas NIP-10/22, menções `#p`,
/// curtidas NIP-25, reposts NIP-18 e zaps NIP-57 validados).
final notificationsProvider =
    StreamProvider.autoDispose<List<AppNotificationEntity>>((ref) async* {
      final session = await ref.watch(authControllerProvider.future);
      if (!session.isAuthenticated) {
        yield const <AppNotificationEntity>[];
        return;
      }

      final myPk = session.pubKeyHex!.toLowerCase();
      final mutedPubKeys = ref.watch(mutedPubKeysProvider);
      final dataSource = ref.watch(nostrDataSourceProvider);
      final interactionMapper = InteractionMapper(
        validator: ref.read(nostrEventValidatorProvider),
      );

      final byId = <String, AppNotificationEntity>{};
      yield const <AppNotificationEntity>[];

      try {
        await dataSource.initRelays();
        await for (final event in dataSource.subscribeFilters([
          NostrFilter(
            kinds: const [
              NostrKinds.shortTextNote,
              NostrKinds.comment,
              NostrKinds.reaction,
              NostrKinds.repost,
              NostrKinds.genericRepost,
              NostrKinds.zapReceipt,
            ],
            p: [myPk],
            limit: 100,
          ),
        ])) {
          final notif = parseNotificationFromEvent(
            event: event,
            currentUserPubKey: myPk,
            interactionMapper: interactionMapper,
          );
          if (notif == null) continue;
          if (mutedPubKeys.contains(notif.actorPubKey.toLowerCase())) continue;

          byId[notif.id] = notif;
          final sorted = byId.values.toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          yield List<AppNotificationEntity>.unmodifiable(sorted);
        }
      } catch (_) {
        // Mantém as notificações já carregadas caso relays fiquem offline.
      }
    });

final unreadNotificationsCountProvider = Provider.autoDispose<int>((ref) {
  final chapterUnseen = ref.watch(
    chapterUpdatesControllerProvider.select((s) => s.unseenCount),
  );
  final notifications = ref.watch(notificationsProvider).value;
  if (notifications == null || notifications.isEmpty) return chapterUnseen;
  final lastSeen = ref.watch(notificationsLastSeenProvider);
  final socialUnread = lastSeen == null
      ? notifications.length
      : notifications.where((n) => n.createdAt.isAfter(lastSeen)).length;
  return socialUnread + chapterUnseen;
});

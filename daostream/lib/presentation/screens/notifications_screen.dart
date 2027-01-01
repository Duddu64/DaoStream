import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/app_notification.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/chapter_updates_controller.dart';
import '../controllers/interaction_controller.dart';
import '../controllers/notifications_controller.dart';
import '../controllers/profile_controller.dart';
import 'reader_screen.dart';
import 'user_profile_screen.dart';
import 'work_detail_screen.dart';

enum _NotificationFilter {
  all('Todas'),
  replies('Respostas & Menções'),
  reactions('Curtidas & Reposts'),
  zaps('Zaps'),
  chapters('Capítulos');

  final String label;
  const _NotificationFilter(this.label);
}

/// Central de Notificações NOSTR (respostas NIP-10/22, menções `#p`,
/// curtidas NIP-25, reposts NIP-18 e zaps NIP-57 validados).
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  _NotificationFilter _filter = _NotificationFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(notificationsLastSeenProvider.notifier).markAllSeen();
        ref.read(chapterUpdatesControllerProvider.notifier).markAllSeen();
      }
    });
  }

  bool _matchesFilter(AppNotificationEntity item) {
    return switch (_filter) {
      _NotificationFilter.all => true,
      _NotificationFilter.chapters => false,
      _NotificationFilter.replies =>
        item.type == NotificationType.reply ||
            item.type == NotificationType.mention,
      _NotificationFilter.reactions =>
        item.type == NotificationType.reaction ||
            item.type == NotificationType.repost,
      _NotificationFilter.zaps => item.type == NotificationType.zap,
    };
  }

  @override
  Widget build(BuildContext context) {
    final authAsync = ref.watch(authControllerProvider);
    final notificationsAsync = ref.watch(notificationsProvider);
    final chapterUpdates = ref.watch(chapterUpdatesControllerProvider);
    final showChapters =
        _filter == _NotificationFilter.all ||
        _filter == _NotificationFilter.chapters;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notificações'),
        actions: [
          IconButton(
            tooltip: 'Atualizar notificações',
            icon: chapterUpdates.isChecking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            onPressed: chapterUpdates.isChecking
                ? null
                : () {
                    ref
                        .read(notificationsLastSeenProvider.notifier)
                        .markAllSeen();
                    ref.invalidate(notificationsProvider);
                    ref
                        .read(chapterUpdatesControllerProvider.notifier)
                        .checkForNewChapters(notify: false);
                  },
          ),
        ],
      ),
      body: authAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Erro: $err')),
        data: (session) {
          if (!session.isAuthenticated && chapterUpdates.alerts.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Conecte sua identidade NOSTR na aba Perfil para ver respostas, menções, curtidas e Zaps.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return Column(
            children: [
              SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  children: [
                    for (final f in _NotificationFilter.values) ...[
                      ChoiceChip(
                        label: Text(
                          f == _NotificationFilter.chapters &&
                                  chapterUpdates.alerts.isNotEmpty
                              ? '${f.label} (${chapterUpdates.alerts.length})'
                              : f.label,
                        ),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: notificationsAsync.when(
                  loading: () => chapterUpdates.alerts.isNotEmpty && showChapters
                      ? ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: chapterUpdates.alerts.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) => _ChapterUpdateTile(
                            alert: chapterUpdates.alerts[idx],
                          ),
                        )
                      : const Center(child: CircularProgressIndicator()),
                  error: (err, _) => Center(child: Text('Erro: $err')),
                  data: (items) {
                    final filteredSocial = items
                        .where(_matchesFilter)
                        .toList(growable: false);
                    final visibleChapterAlerts = showChapters
                        ? chapterUpdates.alerts
                        : const <ChapterUpdateAlert>[];
                    final totalItems =
                        visibleChapterAlerts.length + filteredSocial.length;

                    if (totalItems == 0) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.notifications_none_outlined,
                                size: 48,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Nenhuma notificação nesta categoria ainda.',
                                style: Theme.of(context).textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: totalItems,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        if (index < visibleChapterAlerts.length) {
                          return _ChapterUpdateTile(
                            alert: visibleChapterAlerts[index],
                          );
                        }
                        return _NotificationTile(
                          notification:
                              filteredSocial[index - visibleChapterAlerts.length],
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ChapterUpdateTile extends ConsumerWidget {
  final ChapterUpdateAlert alert;

  const _ChapterUpdateTile({required this.alert});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: cs.primaryContainer,
          foregroundImage: alert.work.coverUrl.isNotEmpty
              ? ResizeImage.resizeIfNeeded(
                  140,
                  null,
                  NetworkImage(alert.work.coverUrl),
                )
              : null,
          child: Icon(Icons.auto_stories_outlined, color: cs.primary, size: 20),
        ),
        title: Text(
          '${alert.work.title} — Cap. ${alert.latestChapter.chapterNumberRaw}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          alert.unreadChaptersCount > 1
              ? '${alert.unreadChaptersCount} novos capítulos não lidos na biblioteca'
              : 'Novo capítulo disponível (${alert.latestChapter.language})',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: FilledButton.tonal(
          onPressed: () {
            ref
                .read(chapterUpdatesControllerProvider.notifier)
                .markChapterSeen(alert.chapterCoordKey);
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ReaderScreen(
                  work: alert.work,
                  chapter: alert.latestChapter,
                  allChapters: alert.allChapters,
                ),
              ),
            );
          },
          child: const Text('Ler'),
        ),
        onTap: () {
          ref
              .read(chapterUpdatesControllerProvider.notifier)
              .markChapterSeen(alert.chapterCoordKey);
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WorkDetailScreen(work: alert.work),
            ),
          );
        },
      ),
    );
  }
}

class _NotificationTile extends ConsumerWidget {
  final AppNotificationEntity notification;

  const _NotificationTile({required this.notification});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final profile = ref
        .watch(profileByPubKeyProvider(notification.actorPubKey))
        .value;
    final shortNpub = Nip19Helper.formatShortPubKey(notification.actorPubKey);
    final actorName =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName.toLowerCase() != notification.actorPubKey
        ? profile.preferredName
        : shortNpub;

    final (IconData icon, Color iconColor, String summary) =
        switch (notification.type) {
          NotificationType.reply => (
            Icons.chat_bubble_outline,
            theme.colorScheme.primary,
            '$actorName respondeu a você',
          ),
          NotificationType.mention => (
            Icons.alternate_email,
            theme.colorScheme.secondary,
            '$actorName mencionou você',
          ),
          NotificationType.reaction => (
            Icons.favorite,
            Colors.redAccent,
            '$actorName curtiu sua publicação',
          ),
          NotificationType.repost => (
            Icons.repeat,
            theme.colorScheme.primary,
            '$actorName repostou sua publicação',
          ),
          NotificationType.zap => (
            Icons.bolt,
            Colors.amber,
            '$actorName enviou ${notification.zapAmountSats ?? 0} sats de Zap',
          ),
        };

    final coord = notification.targetCoordinate;
    final resolvedWork =
        coord != null && coord.kind == NostrKinds.daoStreamWork
        ? ref.watch(workByCoordinateProvider(coord)).value
        : null;

    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: iconColor.withValues(alpha: 0.16),
          child: Icon(icon, color: iconColor, size: 20),
        ),
        title: Text(
          summary,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: notification.content.isNotEmpty &&
                notification.type != NotificationType.reaction
            ? Text(
                notification.content,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              )
            : null,
        trailing: Text(
          _formatRelative(notification.createdAt),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        onTap: () {
          if (coord != null && coord.kind == NostrKinds.daoStreamWork) {
            final work =
                resolvedWork ??
                WorkEntity(
                  id: coord.identifier,
                  coordinate: coord,
                  creatorPubKey: coord.pubkey,
                  title: coord.identifier,
                  updatedAt: notification.createdAt,
                );
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WorkDetailScreen(work: work),
              ),
            );
            return;
          }
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  UserProfileScreen(pubKeyHex: notification.actorPubKey),
            ),
          );
        },
      ),
    );
  }

  String _formatRelative(DateTime ts) {
    final diff = DateTime.now().toUtc().difference(ts.toUtc());
    if (diff.isNegative || diff.inSeconds < 60) return 'agora';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    return '${diff.inDays}d';
  }
}

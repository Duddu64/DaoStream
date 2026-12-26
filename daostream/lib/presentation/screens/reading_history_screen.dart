import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/work.dart';
import '../controllers/library_controller.dart';
import '../controllers/reading_streak_controller.dart';
import 'work_detail_screen.dart';

/// Tela de **Histórico Cronológico & Sequência de Leitura (Reading Streak)**.
class ReadingHistoryScreen extends ConsumerWidget {
  const ReadingHistoryScreen({super.key});

  String _sectionLabel(DateTime timestamp, DateTime nowLocal) {
    final local = timestamp.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Hoje';
    if (diff == 1) return 'Ontem';
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    return '$d/$m/${local.year}';
  }

  void _openEntry(
    BuildContext context,
    WidgetRef ref,
    ReadingHistoryEntry entry,
  ) {
    final coord = entry.workCoordinate;
    final work =
        ref.read(localEventStoreProvider).getWork(coord) ??
        ref.read(libraryControllerProvider).findWorkByCoordinate(coord) ??
        WorkEntity(
          id: coord.identifier,
          coordinate: coord,
          creatorPubKey: coord.pubkey,
          title: entry.workTitle,
          cover: entry.coverUrl.isNotEmpty
              ? MediaAsset(url: entry.coverUrl)
              : null,
          updatedAt: entry.timestamp,
        );
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => WorkDetailScreen(work: work)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final streakState = ref.watch(readingStreakProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final nowLocal = DateTime.now();
    final streak = streakState.currentStreakDays(now: nowLocal);
    final best = streakState.longestStreakDays();
    final weekCount = streakState.chaptersThisWeek(now: nowLocal);
    final weekDots = streakState.last7DaysActivity(now: nowLocal);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Histórico e Sequência'),
        actions: [
          if (streakState.entries.isNotEmpty)
            IconButton(
              tooltip: 'Limpar histórico',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Limpar histórico de leitura?'),
                    content: const Text(
                      'A lista de capítulos recentes será apagada, mas sua sequência de dias e progresso na biblioteca continuam salvos.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: const Text('Cancelar'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: const Text('Limpar'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await ref.read(readingStreakProvider.notifier).clearHistory();
                }
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: streak > 0
                            ? Colors.deepOrange.withValues(alpha: 0.16)
                            : cs.surfaceContainerHighest,
                        child: Icon(
                          Icons.local_fire_department_rounded,
                          color: streak > 0
                              ? Colors.deepOrange
                              : cs.onSurfaceVariant,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              streak == 1
                                  ? '1 dia seguido lendo'
                                  : '$streak dias seguidos lendo',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Recorde: $best ${best == 1 ? 'dia' : 'dias'} • $weekCount cap. nos últimos 7 dias',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final day in weekDots)
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: day.active
                                    ? Colors.deepOrange
                                    : cs.surfaceContainerHighest,
                                border: day.isToday
                                    ? Border.all(color: cs.primary, width: 2)
                                    : null,
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                day.active
                                    ? Icons.check_rounded
                                    : Icons.circle_outlined,
                                size: day.active ? 16 : 10,
                                color: day.active
                                    ? Colors.white
                                    : cs.onSurfaceVariant.withValues(
                                        alpha: 0.5,
                                      ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              day.label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: day.isToday
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: day.isToday
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (streakState.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.history_toggle_off_rounded,
                      size: 48,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Seu histórico aparecerá aqui assim que você ler seu próximo capítulo.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            for (var i = 0; i < streakState.entries.length; i++) ...[
              if (i == 0 ||
                  _sectionLabel(streakState.entries[i].timestamp, nowLocal) !=
                      _sectionLabel(
                        streakState.entries[i - 1].timestamp,
                        nowLocal,
                      ))
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                  child: Text(
                    _sectionLabel(streakState.entries[i].timestamp, nowLocal),
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
                  ),
                ),
              _HistoryTile(
                entry: streakState.entries[i],
                onTap: () => _openEntry(context, ref, streakState.entries[i]),
                onRemove: () => ref
                    .read(readingStreakProvider.notifier)
                    .removeEntry(streakState.entries[i].dedupeKey),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  final ReadingHistoryEntry entry;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _HistoryTile({
    required this.entry,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final safeCover = NostrUrlValidator.sanitizeHttpsUrl(entry.coverUrl);
    final local = entry.timestamp.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 44,
            height: 60,
            child: safeCover != null
                ? Image(
                    image: ResizeImage.resizeIfNeeded(
                      128,
                      null,
                      NetworkImage(safeCover),
                    ),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: cs.surfaceContainerHighest,
                      child: const Icon(Icons.menu_book_outlined, size: 18),
                    ),
                  )
                : Container(
                    color: cs.surfaceContainerHighest,
                    child: const Icon(Icons.menu_book_outlined, size: 18),
                  ),
          ),
        ),
        title: Text(
          entry.workTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          'Cap. ${entry.chapterNumberRaw} • Pág. ${entry.page + 1} • $hh:$mm',
        ),
        trailing: IconButton(
          tooltip: 'Remover do histórico',
          icon: const Icon(Icons.close, size: 18),
          onPressed: onRemove,
        ),
        onTap: onTap,
      ),
    );
  }
}

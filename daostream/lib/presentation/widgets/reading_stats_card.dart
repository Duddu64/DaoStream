import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/reading_list.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/reading_streak_controller.dart';
import '../screens/reading_history_screen.dart';
import '../utils/reading_stats.dart';
import 'post_composer_sheet.dart';

/// Abre um bottom sheet para compartilhar uma lista pública NIP-51 (`kind: 30003`)
/// copiando o resumo ou publicando diretamente no Feed NOSTR.
Future<void> showShareReadingListSheet(
  BuildContext context, {
  ReadingListCategory initialCategory = ReadingListCategory.favorites,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ShareReadingListSheet(initialCategory: initialCategory),
  );
}

/// Card compacto de estatísticas de leitura exibido no Perfil do usuário.
class ReadingStatsCard extends ConsumerWidget {
  const ReadingStatsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryControllerProvider);
    final streakState = ref.watch(readingStreakProvider);
    final stats = ReadingStats.fromLibrary(library);
    final streakDays = streakState.currentStreakDays();
    final weekDots = streakState.last7DaysActivity();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.bar_chart_rounded, size: 18, color: cs.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Estatísticas de Leitura',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Histórico e Sequência',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ReadingHistoryScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.history_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                TextButton.icon(
                  onPressed: () => showShareReadingListSheet(context),
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: const Text('Compartilhar lista'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ReadingHistoryScreen(),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.local_fire_department_rounded,
                      size: 18,
                      color: streakDays > 0
                          ? Colors.deepOrange
                          : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      streakDays == 1
                          ? '1 dia seguido'
                          : '$streakDays dias seguidos',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final d in weekDots)
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.only(left: 4),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: d.active
                                  ? Colors.deepOrange
                                  : cs.outlineVariant.withValues(alpha: 0.45),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _MiniMetric(
                    value: '${stats.totalChaptersRead}',
                    label: 'Cap. lidos',
                    color: cs.primary,
                  ),
                ),
                Expanded(
                  child: _MiniMetric(
                    value: '${stats.readingCount}',
                    label: 'Lendo',
                    color: cs.secondary,
                  ),
                ),
                Expanded(
                  child: _MiniMetric(
                    value: '${stats.completedCount}',
                    label: 'Concluídos',
                    color: Colors.green,
                  ),
                ),
                Expanded(
                  child: _MiniMetric(
                    value: '${stats.favoritesCount}',
                    label: 'Favoritos',
                    color: Colors.amber.shade700,
                  ),
                ),
              ],
            ),
            if (stats.topGenres.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final g in stats.topGenres)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(
                          alpha: 0.65,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${g.name} (${g.count})',
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _MiniMetric({
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _ShareReadingListSheet extends ConsumerStatefulWidget {
  final ReadingListCategory initialCategory;

  const _ShareReadingListSheet({required this.initialCategory});

  @override
  ConsumerState<_ShareReadingListSheet> createState() =>
      _ShareReadingListSheetState();
}

class _ShareReadingListSheetState
    extends ConsumerState<_ShareReadingListSheet> {
  late ReadingListCategory _selected;

  static const _categories = <ReadingListCategory>[
    ReadingListCategory.favorites,
    ReadingListCategory.reading,
    ReadingListCategory.completed,
    ReadingListCategory.planToRead,
    ReadingListCategory.onHold,
  ];

  @override
  void initState() {
    super.initState();
    _selected = widget.initialCategory;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final library = ref.watch(libraryControllerProvider);
    final auth = ref.watch(authControllerProvider).value;
    final works = library.worksIn(_selected);
    final shareText = buildShareableReadingListText(
      category: _selected,
      works: works,
      ownerPubKeyHex: auth?.pubKeyHex,
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Compartilhar lista pública (NIP-51)',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final cat in _categories)
                    ChoiceChip(
                      label: Text(
                        '${cat.defaultTitle} (${library.worksIn(cat).length})',
                      ),
                      selected: _selected == cat,
                      onSelected: (_) => setState(() => _selected = cat),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (works.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(
                      'Nenhuma obra nesta lista ainda. Adicione títulos no catálogo para compartilhar.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    shareText,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: shareText),
                          );
                          if (!context.mounted) return;
                          Navigator.of(context).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Lista pública copiada para a área de transferência.',
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: const Text('Copiar texto'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          final rootCtx = context;
                          Navigator.of(context).pop();
                          showModalBottomSheet<bool>(
                            context: rootCtx,
                            isScrollControlled: true,
                            showDragHandle: true,
                            builder: (_) => PostComposerSheet(
                              initialContent: shareText,
                              initialWork: works.first,
                            ),
                          );
                        },
                        icon: const Icon(Icons.send_rounded, size: 16),
                        label: const Text('Publicar no Feed'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

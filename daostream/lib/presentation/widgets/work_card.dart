import 'package:flutter/material.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/performance/image_memory_tuning.dart';
import '../../domain/entities/work.dart';

/// Poster-card minimalista (Grafite & Azul-Ciano) para vitrines de obras:
/// capa cheia com gradient scrim na base, selo discreto de tipo, badge de
/// progresso e transição Hero suave para `WorkDetailScreen`.
class WorkCard extends StatelessWidget {
  final WorkEntity work;
  final VoidCallback onTap;
  final String? badgeText;
  final bool enableHero;

  const WorkCard({
    super.key,
    required this.work,
    required this.onTap,
    this.badgeText,
    this.enableHero = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final coverWidget = work.coverUrl.isNotEmpty
        ? Image.network(
            work.coverUrl,
            fit: BoxFit.cover,
            cacheWidth: ImageMemoryTuning.computeThumbnailCacheWidth(context),
            errorBuilder: (_, _, _) => _CoverFallback(work: work),
          )
        : _CoverFallback(work: work);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (enableHero)
              Hero(
                tag: 'work-cover-${work.canonicalKey}',
                child: coverWidget,
              )
            else
              coverWidget,
            // Gradient scrim na base para leitura nítida do título sobre qualquer capa
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.48, 0.78, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.12),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.72),
                      Colors.black.withValues(alpha: 0.94),
                    ],
                  ),
                ),
              ),
            ),
            // Selo de tipo (MANGA / MANHUA / MANHWA / WEBTOON) + selo Curadoria Oficial
            Positioned(
              top: 8,
              left: 8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1115).withValues(alpha: 0.80),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: Text(
                      work.workType.name.toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: const Color(0xFFE2E8F0),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  if (DaoStreamCurators.isOfficialCurator(
                    work.creatorPubKey,
                  )) ...[
                    const SizedBox(width: 4),
                    Tooltip(
                      message: 'Curadoria Oficial DaoStream',
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F1115).withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.65,
                            ),
                          ),
                        ),
                        child: Icon(
                          Icons.verified_rounded,
                          size: 13,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Badge de progresso (Cap. X) no topo direito
            if (badgeText != null)
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 120),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeText!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimary,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            // Título e gêneros ancorados na base
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    work.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  if (work.genres.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      work.genres.take(2).map((g) => g.name).join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: const Color(0xFFCBD5E1),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoverFallback extends StatelessWidget {
  final WorkEntity work;

  const _CoverFallback({required this.work});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            theme.colorScheme.surfaceContainerHigh,
            theme.colorScheme.surfaceContainerLowest,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.auto_stories_outlined,
          size: 40,
          color: theme.colorScheme.primary.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

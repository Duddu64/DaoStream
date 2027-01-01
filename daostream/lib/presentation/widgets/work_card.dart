import 'package:flutter/material.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/performance/image_memory_tuning.dart';
import '../../domain/entities/work.dart';

/// Poster-card minimalista (Grafite & Azul-Ciano) para vitrines de obras:
/// capa cheia com gradient scrim na base, selo discreto de tipo, badge de
/// progresso/biblioteca/favorito/nota e transição Hero suave para `WorkDetailScreen`.
class WorkCard extends StatelessWidget {
  final WorkEntity work;
  final VoidCallback onTap;
  final String? badgeText;
  final String? libraryStatusLabel;
  final Color? libraryStatusColor;
  final bool isFavorite;
  final double? ratingScore;
  final int? rankNumber;
  final bool enableHero;

  const WorkCard({
    super.key,
    required this.work,
    required this.onTap,
    this.badgeText,
    this.libraryStatusLabel,
    this.libraryStatusColor,
    this.isFavorite = false,
    this.ratingScore,
    this.rankNumber,
    this.enableHero = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveTopRightLabel = badgeText ?? libraryStatusLabel;
    final effectiveTopRightColor = badgeText != null
        ? theme.colorScheme.primary
        : (libraryStatusColor ?? theme.colorScheme.primary);
    final effectiveTopRightTextColor = badgeText != null
        ? theme.colorScheme.onPrimary
        : Colors.white;

    final coverWidget = work.coverUrl.isNotEmpty
        ? Image.network(
            work.coverUrl,
            fit: BoxFit.cover,
            cacheWidth: ImageMemoryTuning.computeThumbnailCacheWidth(context),
            errorBuilder: (_, _, _) => _CoverFallback(work: work),
          )
        : _CoverFallback(work: work);

    return RepaintBoundary(
      child: Card(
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
                      Colors.black.withValues(alpha: 0.14),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.72),
                      Colors.black.withValues(alpha: 0.94),
                    ],
                  ),
                ),
              ),
            ),
            // Selo de tipo / ranking (#1, #2, #3) + selo Curadoria Oficial
            Positioned(
              top: 6,
              left: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (rankNumber != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: rankNumber == 1
                            ? const Color(0xFFF59E0B)
                            : theme.colorScheme.primary,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '#$rankNumber',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: Colors.black,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ] else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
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
                          fontSize: 9,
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
                        padding: const EdgeInsets.all(2.5),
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
                          size: 12,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Badge de progresso (Cap. X) / status da biblioteca + favorito no topo direito
            if (effectiveTopRightLabel != null || isFavorite)
              Positioned(
                top: 6,
                right: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (effectiveTopRightLabel != null)
                      Container(
                        constraints: const BoxConstraints(maxWidth: 96),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: effectiveTopRightColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          effectiveTopRightLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: effectiveTopRightTextColor,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (badgeText != null && libraryStatusLabel != null) ...[
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: (libraryStatusColor ?? Colors.blueGrey)
                              .withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          libraryStatusLabel!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white,
                            fontSize: 8.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (isFavorite) ...[
                      const SizedBox(height: 3),
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F1115).withValues(alpha: 0.78),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.favorite_rounded,
                          size: 11,
                          color: Colors.pinkAccent,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            // Título, nota e gêneros ancorados na base
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ratingScore != null && ratingScore! > 0) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 3),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F1115).withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.star_rounded,
                            size: 11,
                            color: Colors.amber,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            ratingScore!.toStringAsFixed(1),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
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
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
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

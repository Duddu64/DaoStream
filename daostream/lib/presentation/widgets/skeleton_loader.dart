import 'package:flutter/material.dart';

/// Bloco skeleton minimalista para estados de carregamento sem spinners crus.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double borderRadius;

  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(
      context,
    ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.65);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }
}

/// Lista skeleton simulando cards do feed enquanto os relays respondem.
class FeedSkeletonList extends StatelessWidget {
  const FeedSkeletonList({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
      itemCount: 4,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, _) {
        return const Card(
          child: Padding(
            padding: EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    SkeletonBox(width: 34, height: 34, borderRadius: 17),
                    SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(width: 120, height: 12),
                        SizedBox(height: 6),
                        SkeletonBox(width: 80, height: 10),
                      ],
                    ),
                  ],
                ),
                SizedBox(height: 12),
                SkeletonBox(width: double.infinity, height: 12),
                SizedBox(height: 8),
                SkeletonBox(width: 240, height: 12),
                SizedBox(height: 14),
                Row(
                  children: [
                    SkeletonBox(width: 44, height: 18, borderRadius: 9),
                    SizedBox(width: 12),
                    SkeletonBox(width: 44, height: 18, borderRadius: 9),
                    SizedBox(width: 12),
                    SkeletonBox(width: 44, height: 18, borderRadius: 9),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Grid skeleton simulando poster cards do catálogo.
class CatalogSkeletonGrid extends StatelessWidget {
  const CatalogSkeletonGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth >= 900
            ? 5
            : constraints.maxWidth >= 600
            ? 3
            : 2;
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.65,
          ),
          itemCount: crossAxisCount * 2,
          itemBuilder: (context, _) => const Card(
            clipBehavior: Clip.antiAlias,
            child: SkeletonBox(
              width: double.infinity,
              height: double.infinity,
              borderRadius: 0,
            ),
          ),
        );
      },
    );
  }
}

/// Marca minimalista do DaoStream (usa o ícone oficial ou fallback geométrico).
class DaoStreamBrandMark extends StatelessWidget {
  final double size;

  const DaoStreamBrandMark({super.key, this.size = 28});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Image.asset(
        'assets/branding/daostream_logo.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(size * 0.24),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.auto_stories_rounded,
            size: size * 0.6,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

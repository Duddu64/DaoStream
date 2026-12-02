import 'package:flutter/material.dart';

/// Bloco reutilizável de proteção NIP-36 (`content-warning` / spoilers).
class SpoilerShield extends StatefulWidget {
  final String warning;
  final Widget child;

  const SpoilerShield({
    super.key,
    required this.warning,
    required this.child,
  });

  @override
  State<SpoilerShield> createState() => _SpoilerShieldState();
}

class _SpoilerShieldState extends State<SpoilerShield> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    if (_revealed) return widget.child;

    final theme = Theme.of(context);
    return Semantics(
      label: 'Conteúdo oculto por aviso: ${widget.warning}',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.warning,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => setState(() => _revealed = true),
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: const Text('Mostrar conteúdo'),
            ),
          ],
        ),
      ),
    );
  }
}

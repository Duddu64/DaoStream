import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/post.dart';
import '../controllers/auth_controller.dart';
import '../controllers/profile_controller.dart';
import '../controllers/social_poll_controller.dart';
import '../screens/post_thread_screen.dart';

/// Card interativo de **Enquete NIP-88 (`kind: 1018`)** embutido no [PostCard].
class PollCardWidget extends ConsumerStatefulWidget {
  final PostEntity post;

  const PollCardWidget({super.key, required this.post});

  @override
  ConsumerState<PollCardWidget> createState() => _PollCardWidgetState();
}

class _PollCardWidgetState extends ConsumerState<PollCardWidget> {
  bool _voting = false;

  Future<void> _vote(String optionId) async {
    if (_voting) return;
    final poll = widget.post.poll;
    if (poll == null || poll.isEnded) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para votar.'),
        ),
      );
      return;
    }

    setState(() => _voting = true);
    try {
      await publishPollVote(
        ref: ref,
        pollEventId: widget.post.id,
        optionId: optionId,
        signer: session.signer!,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao registrar voto: $e')),
      );
    } finally {
      if (mounted) setState(() => _voting = false);
    }
  }

  String _formatRemaining(DateTime? endsAt) {
    if (endsAt == null) return 'Enquete aberta';
    final diff = endsAt.toUtc().difference(DateTime.now().toUtc());
    if (diff.isNegative) return 'Enquete encerrada';
    if (diff.inDays >= 1) return 'Encerra em ${diff.inDays}d';
    if (diff.inHours >= 1) return 'Encerra em ${diff.inHours}h';
    final mins = diff.inMinutes.clamp(1, 59);
    return 'Encerra em ${mins}min';
  }

  @override
  Widget build(BuildContext context) {
    final poll = widget.post.poll;
    if (poll == null || !poll.isValid) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final summary =
        ref.watch(pollVotesProvider(widget.post.id)).value ??
        const PollVoteSummary();
    final hasVoted = summary.currentUserVoteOptionId != null;
    final showResults = hasVoted || poll.isEnded || summary.totalVotes > 0;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final opt in poll.options) ...[
            _PollOptionBar(
              label: opt.label,
              ratio: summary.ratioFor(opt.id),
              percent: (summary.ratioFor(opt.id) * 100).round(),
              selected: summary.currentUserVoteOptionId == opt.id,
              showResults: showResults,
              disabled: poll.isEnded || _voting,
              onTap: () => _vote(opt.id),
            ),
            if (opt != poll.options.last) const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.poll_outlined, size: 14, color: cs.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                '${summary.totalVotes} ${summary.totalVotes == 1 ? 'voto' : 'votos'} • ${_formatRemaining(poll.endsAt)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PollOptionBar extends StatelessWidget {
  final String label;
  final double ratio;
  final int percent;
  final bool selected;
  final bool showResults;
  final bool disabled;
  final VoidCallback onTap;

  const _PollOptionBar({
    required this.label,
    required this.ratio,
    required this.percent,
    required this.selected,
    required this.showResults,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: disabled ? null : onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? cs.primary
                  : cs.outlineVariant.withValues(alpha: 0.65),
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Stack(
            children: [
              if (showResults)
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: ratio.clamp(0.0, 1.0),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 280),
                      color: selected
                          ? cs.primary.withValues(alpha: 0.24)
                          : cs.onSurface.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    if (selected) ...[
                      Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (showResults) ...[
                      const SizedBox(width: 8),
                      Text(
                        '$percent%',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: selected ? cs.primary : cs.onSurfaceVariant,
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

/// Cartão embutido de **Quote-Repost (NIP-18 `q` tag)** exibindo a prévia do post citado.
class QuotedPostEmbed extends ConsumerWidget {
  final String quotedEventId;

  const QuotedPostEmbed({super.key, required this.quotedEventId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final quotedAsync = ref.watch(quotedPostProvider(quotedEventId));
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: quotedAsync.when(
        loading: () => Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                'Carregando post citado...',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        error: (_, _) => const SizedBox.shrink(),
        data: (quoted) {
          if (quoted == null) {
            return Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Icon(
                    Icons.format_quote_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Post citado (${quotedEventId.substring(0, 10)}…)',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          final authorProfile = ref
              .watch(profileByPubKeyProvider(quoted.authorPubKey))
              .value;
          final authorName =
              authorProfile?.preferredName ??
              Nip19Helper.formatShortPubKey(quoted.authorPubKey);
          final safeAvatar = NostrUrlValidator.sanitizeHttpsUrl(
            authorProfile?.pictureUrl,
          );

          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PostThreadScreen(rootPost: quoted),
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 10,
                        backgroundColor: cs.primaryContainer,
                        backgroundImage: safeAvatar != null
                            ? ResizeImage.resizeIfNeeded(
                                64,
                                null,
                                NetworkImage(safeAvatar),
                              )
                            : null,
                        child: safeAvatar == null
                            ? Icon(
                                Icons.person,
                                size: 12,
                                color: cs.primary,
                              )
                            : null,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          authorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.format_quote_rounded,
                        size: 15,
                        color: cs.primary,
                      ),
                    ],
                  ),
                  if (quoted.displayContent.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      quoted.displayContent,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

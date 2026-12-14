import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/nostr/nostr_kinds.dart';
import '../../../core/nostr/nostr_parsers.dart';
import '../../../core/providers/network.dart';
import '../../../domain/entities/review.dart';
import '../../../domain/entities/work.dart';
import '../../controllers/auth_controller.dart';
import '../spoiler_shield.dart';

class WorkReviewsTab extends StatelessWidget {
  final AsyncValue<List<ReviewEntity>> reviewsAsync;
  final VoidCallback onWriteReview;

  const WorkReviewsTab({
    super.key,
    required this.reviewsAsync,
    required this.onWriteReview,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onWriteReview,
              icon: const Icon(Icons.rate_review_outlined),
              label: const Text('Escrever ou editar minha review (kind 35003)'),
            ),
          ),
        ),
        Expanded(
          child: reviewsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('Erro: $err')),
            data: (reviews) {
              if (reviews.isEmpty) {
                return const Center(
                  child: Text('Nenhuma review publicada ainda.'),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: reviews.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final review = reviews[index];
                  final body = Text(review.content);
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  Nip19Helper.formatShortPubKey(
                                    review.authorPubKey,
                                  ),
                                  style: Theme.of(context).textTheme.labelMedium,
                                ),
                              ),
                              Chip(
                                avatar: const Icon(Icons.star, size: 15),
                                label: Text(
                                  '${review.normalizedScore10.toStringAsFixed(1)}/10',
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (review.hasSpoilerWarning)
                            SpoilerShield(
                              warning: review.spoilerWarning!,
                              child: body,
                            )
                          else
                            body,
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class WorkReviewComposerSheet extends ConsumerStatefulWidget {
  final WorkEntity work;

  const WorkReviewComposerSheet({super.key, required this.work});

  @override
  ConsumerState<WorkReviewComposerSheet> createState() =>
      _WorkReviewComposerSheetState();
}

class _WorkReviewComposerSheetState
    extends ConsumerState<WorkReviewComposerSheet> {
  final _contentController = TextEditingController();
  double _rating = 8.0;
  ReviewVerdict _verdict = ReviewVerdict.recommended;
  bool _hasSpoiler = false;
  bool _submitting = false;

  @override
  void dispose() {
    _contentController.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para avaliar.'),
        ),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final review = ReviewEntity(
        id: '',
        coordinate: AddressableCoordinate(
          kind: NostrKinds.daoStreamReview,
          pubkey: session.pubKeyHex!,
          identifier: 'review:${widget.work.coordinate.toTagValue()}',
        ),
        workCoordinate: widget.work.coordinate,
        externalIds: widget.work.externalIds,
        authorPubKey: session.pubKeyHex!,
        rating: _rating,
        verdict: _verdict,
        content: _contentController.text.trim(),
        spoilerWarning: _hasSpoiler ? 'Contém spoilers' : null,
        createdAt: DateTime.now().toUtc(),
      );
      await ref.read(workRepositoryProvider).publishReview(
        review: review,
        signer: session.signer!,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Falha ao publicar review: $e')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Avaliar ${widget.work.title}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text('Nota: ${_rating.toStringAsFixed(1)}/10'),
              Expanded(
                child: Slider(
                  value: _rating,
                  min: 0,
                  max: 10,
                  divisions: 20,
                  onChanged: (v) => setState(() => _rating = v),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Recomendo'),
                selected: _verdict == ReviewVerdict.recommended,
                onSelected: (_) =>
                    setState(() => _verdict = ReviewVerdict.recommended),
              ),
              ChoiceChip(
                label: const Text('Misto'),
                selected: _verdict == ReviewVerdict.mixed,
                onSelected: (_) =>
                    setState(() => _verdict = ReviewVerdict.mixed),
              ),
              ChoiceChip(
                label: const Text('Não recomendo'),
                selected: _verdict == ReviewVerdict.notRecommended,
                onSelected: (_) =>
                    setState(() => _verdict = ReviewVerdict.notRecommended),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _contentController,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: 'Escreva sua análise sobre arte, enredo, personagens...',
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Contém spoilers (NIP-36)'),
            value: _hasSpoiler,
            onChanged: (v) => setState(() => _hasSpoiler = v),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submitting ? null : _publish,
              child: Text(_submitting ? 'Publicando...' : 'Publicar review'),
            ),
          ),
        ],
      ),
    );
  }
}

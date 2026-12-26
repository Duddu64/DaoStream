import 'dart:async';

import 'package:dart_nostr/dart_nostr.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../data/mappers/post_mapper.dart';
import '../../domain/entities/post.dart';
import '../../domain/services/nostr_signer.dart';
import 'auth_controller.dart';
import 'feed_controller.dart';

/// Resumo agregado dos votos de uma enquete NIP-88 (`kind: 1018`).
/// Garante no máximo 1 voto por `pubkey` (vence o voto mais recente).
class PollVoteSummary {
  final Map<String, int> countsByOption;
  final String? currentUserVoteOptionId;

  const PollVoteSummary({
    this.countsByOption = const <String, int>{},
    this.currentUserVoteOptionId,
  });

  int get totalVotes =>
      countsByOption.values.fold<int>(0, (sum, count) => sum + count);

  int countFor(String optionId) => countsByOption[optionId] ?? 0;

  double ratioFor(String optionId) {
    final total = totalVotes;
    if (total <= 0) return 0.0;
    return (countFor(optionId) / total).clamp(0.0, 1.0);
  }
}

/// Estado local otimista de votos em enquetes (`pollEventId -> optionId`),
/// para feedback imediato antes do relay ecoar o evento `kind: 1018`.
class LocalPollVotesNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const <String, String>{};

  void recordVote(String pollEventId, String optionId) {
    final normPoll = pollEventId.trim().toLowerCase();
    if (normPoll.isEmpty || optionId.trim().isEmpty) return;
    state = Map<String, String>.unmodifiable(<String, String>{
      ...state,
      normPoll: optionId.trim(),
    });
  }
}

final localPollVotesProvider =
    NotifierProvider<LocalPollVotesNotifier, Map<String, String>>(
      LocalPollVotesNotifier.new,
    );

/// Publica um voto **NIP-88 (`kind: 1018`)** para uma enquete.
Future<void> publishPollVote({
  required WidgetRef ref,
  required String pollEventId,
  required String optionId,
  required NostrSigner signer,
}) async {
  final normPoll = pollEventId.trim().toLowerCase();
  if (!isValidHex64(normPoll)) return;
  final cleanOption = optionId.trim();
  if (cleanOption.isEmpty) return;

  ref.read(localPollVotesProvider.notifier).recordVote(normPoll, cleanOption);

  final dataSource = ref.read(nostrDataSourceProvider);
  await dataSource.initRelays();
  await dataSource.publishEvent(
    kind: NostrKinds.pollResponse,
    content: '',
    tags: <List<String>>[
      ['e', normPoll],
      ['response', cleanOption],
    ],
    signer: signer,
  );
}

/// Carrega os votos NIP-88 (`kind: 1018`) de uma enquete com janela curta (3.5s)
/// combinando com o voto otimista local.
final pollVotesProvider = StreamProvider.autoDispose
    .family<PollVoteSummary, String>((ref, pollEventId) async* {
      final normPoll = pollEventId.trim().toLowerCase();
      final currentPubKey = ref
          .watch(authControllerProvider)
          .value
          ?.pubKeyHex
          ?.toLowerCase();
      final localVote = ref.watch(
        localPollVotesProvider.select((m) => m[normPoll]),
      );

      final latestVoteByVoter =
          <String, ({String optionId, DateTime createdAt})>{};

      PollVoteSummary buildSummary() {
        final counts = <String, int>{};
        final effectiveByVoter = <String, String>{
          for (final entry in latestVoteByVoter.entries)
            entry.key: entry.value.optionId,
        };
        if (localVote != null && localVote.isNotEmpty) {
          final voterKey = currentPubKey ?? '_local_user';
          effectiveByVoter[voterKey] = localVote;
        }
        for (final optId in effectiveByVoter.values) {
          counts[optId] = (counts[optId] ?? 0) + 1;
        }
        final userVote =
            localVote ??
            (currentPubKey != null ? effectiveByVoter[currentPubKey] : null);
        return PollVoteSummary(
          countsByOption: Map<String, int>.unmodifiable(counts),
          currentUserVoteOptionId: userVote,
        );
      }

      yield buildSummary();
      if (!isValidHex64(normPoll)) return;

      try {
        final dataSource = ref.read(nostrDataSourceProvider);
        await dataSource.initRelays();
        final stream = dataSource
            .subscribeFilters([
              NostrFilter(
                kinds: const [NostrKinds.pollResponse],
                e: [normPoll],
                limit: 200,
              ),
            ])
            .timeout(const Duration(milliseconds: 3500));

        await for (final event in stream) {
          final voter = event.pubkey.trim().toLowerCase();
          final createdAt = event.createdAt?.toUtc() ?? DateTime.now().toUtc();
          if (!isValidHex64(voter)) continue;

          String? optionId;
          for (final tag in event.tags ?? const <List<String>>[]) {
            if (tag.length >= 2 && tag[0] == 'response') {
              optionId = tag[1].trim();
              break;
            }
          }
          if (optionId == null || optionId.isEmpty) continue;

          final existing = latestVoteByVoter[voter];
          if (existing == null || createdAt.isAfter(existing.createdAt)) {
            latestVoteByVoter[voter] = (
              optionId: optionId,
              createdAt: createdAt,
            );
            yield buildSummary();
          }
        }
      } catch (_) {
        // Timeout normal após coleta inicial; mantém resumo já emitido.
      }
    });

/// Resolve um post citado (`q` tag NIP-18) usando cache do Feed primeiro
/// e fallback single-shot nos relays (timeout 3.5s).
final quotedPostProvider = FutureProvider.autoDispose
    .family<PostEntity?, String>((ref, eventId) async {
      final normId = eventId.trim().toLowerCase();
      if (!isValidHex64(normId)) return null;

      // 1) Cache imediato do Feed em memória (custo zero!)
      final feedPosts = ref.read(manhuaFeedProvider).value;
      if (feedPosts != null) {
        for (final p in feedPosts) {
          if (p.id.toLowerCase() == normId) return p;
        }
      }

      // 2) Fallback single-shot nos relays
      try {
        final dataSource = ref.read(nostrDataSourceProvider);
        await dataSource.initRelays();
        final mapper = PostMapper();
        final stream = dataSource
            .subscribeFilters([
              NostrFilter(
                ids: [normId],
                kinds: const [NostrKinds.shortTextNote],
                limit: 1,
              ),
            ])
            .timeout(const Duration(milliseconds: 3500));

        await for (final event in stream) {
          final mapped = mapper.tryFromNostrEvent(event);
          if (mapped != null) return mapped;
        }
      } catch (_) {
        return null;
      }
      return null;
    });

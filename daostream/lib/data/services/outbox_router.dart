import '../../core/nostr/nostr_kinds.dart';
import '../datasources/local_event_store.dart';

/// Roteador NIP-65 (Outbox Model):
/// - Para **leitura** de autores seguidos: consulta os relays `write` de cada autor;
/// - Para **escrita/publicação**: envia aos relays `write` do autor + relays `read`
///   dos usuários mencionados/marcados (`p`), com fallback aos relays bootstrap.
class OutboxRouter {
  final ILocalEventStore _localStore;
  final List<String> _bootstrapRelays;

  OutboxRouter(
    this._localStore, {
    List<String>? bootstrapRelays,
  }) : _bootstrapRelays =
           bootstrapRelays ?? NostrRelayConfig.resolveBootstrapRelays();

  /// Seleciona um conjunto compacto de relays de leitura que maximiza a cobertura
  /// dos autores solicitados (evita abrir dezenas de WebSockets desnecessários).
  List<String> selectReadRelaysForAuthors(
    List<String> authorPubKeys, {
    int maxRelaysPerAuthor = 2,
    int maxTotalRelays = 8,
  }) {
    if (authorPubKeys.isEmpty) return List.unmodifiable(_bootstrapRelays);

    final relayScore = <String, int>{};
    var authorsWithoutRelayList = 0;

    for (final pk in authorPubKeys.map((e) => e.toLowerCase()).toSet()) {
      final list = _localStore.getRelayList(pk);
      final writeRelays = list?.writeRelays ?? const <String>[];
      if (writeRelays.isEmpty) {
        authorsWithoutRelayList++;
        continue;
      }

      for (final relay in writeRelays.take(maxRelaysPerAuthor)) {
        relayScore[relay] = (relayScore[relay] ?? 0) + 1;
      }
    }

    final ranked = relayScore.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final selected = <String>[
      for (final entry in ranked.take(maxTotalRelays)) entry.key,
    ];

    if (authorsWithoutRelayList > 0 || selected.isEmpty) {
      for (final bootstrap in _bootstrapRelays) {
        if (selected.length >= maxTotalRelays) break;
        if (!selected.contains(bootstrap)) selected.add(bootstrap);
      }
    }

    return List.unmodifiable(selected);
  }

  /// Seleciona relays de destino para publicar um evento do autor.
  List<String> selectWriteRelaysForPublish({
    required String authorPubKey,
    List<String> taggedPubKeys = const [],
    int maxRelaysPerRecipient = 2,
    int maxTotalRelays = 10,
  }) {
    final selected = <String>[];

    void addUnique(String url) {
      if (selected.length < maxTotalRelays && !selected.contains(url)) {
        selected.add(url);
      }
    }

    // 1. Outbox do próprio autor (`write`).
    final authorList = _localStore.getRelayList(authorPubKey.toLowerCase());
    for (final relay in authorList?.writeRelays ?? const <String>[]) {
      addUnique(relay);
    }

    // 2. Inbox dos destinatários (`read`).
    for (final target in taggedPubKeys.map((e) => e.toLowerCase()).toSet()) {
      final targetList = _localStore.getRelayList(target);
      for (final relay in (targetList?.readRelays ?? const <String>[]).take(
        maxRelaysPerRecipient,
      )) {
        addUnique(relay);
      }
    }

    // 3. Fallback para relays bootstrap se o autor ainda não publicou kind: 10002.
    if (selected.isEmpty) {
      for (final bootstrap in _bootstrapRelays) {
        addUnique(bootstrap);
      }
    }

    return List.unmodifiable(selected);
  }
}

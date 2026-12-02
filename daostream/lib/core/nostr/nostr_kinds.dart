/// Constantes de protocolo NOSTR (NIPs oficiais + extensões DaoStream).
///
/// Extensões customizadas usam a faixa addressable livre `35001–35003`
/// para evitar colisão com NIP-51 (`kind: 30000` Follow Sets).
abstract final class NostrKinds {
  // NIP-01 / NIP-02 / NIP-09 / NIP-17 / NIP-18 / NIP-25 / NIP-59
  static const int metadata = 0;
  static const int shortTextNote = 1;
  static const int followList = 3;
  static const int eventDeletion = 5;
  static const int repost = 6;
  static const int reaction = 7;
  static const int seal = 13;
  static const int directMessage = 14;
  static const int genericRepost = 16;
  static const int giftWrap = 1059;
  static const int dmRelayList = 10050;

  // NIP-22 / NIP-56 / NIP-32 / NIP-57
  static const int comment = 1111;
  static const int report = 1984;
  static const int label = 1985;
  static const int zapRequest = 9734;
  static const int zapReceipt = 9735;

  // NIP-51 / NIP-65 / NIP-46 / BUD-01/02/03
  static const int muteList = 10000;
  static const int relayList = 10002;
  static const int blossomServerList = 10063;
  static const int nip46NostrConnect = 24133;
  static const int blossomAuth = 24242;
  static const int followSets = 30000;
  static const int bookmarkSet = 30003;

  // NIP-23 / NIP-78
  static const int longFormContent = 30023;
  static const int appSpecificData = 30078;

  // Extensões customizadas DaoStream (addressable, requerem tag `alt` NIP-31)
  static const int daoStreamWork = 35001;
  static const int daoStreamChapter = 35002;
  static const int daoStreamReview = 35003;
}

abstract final class DaoStreamSchemas {
  static const String workV1 = 'daostream.work.v1';
  static const String chapterV1 = 'daostream.chapter.v1';
  static const String reviewV1 = 'daostream.review.v1';
  static const String progressV1 = 'daostream.progress.v1';
}

abstract final class NostrRelayConfig {
  static const String _envRelays = String.fromEnvironment('NOSTR_RELAYS');

  static const List<String> defaultRelays = <String>[
    'wss://relay.damus.io',
    'wss://nos.lol',
    'wss://relay.primal.net',
  ];

  static List<String> resolveBootstrapRelays() {
    if (_envRelays.trim().isEmpty) {
      return defaultRelays;
    }

    final parsed = _envRelays
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.startsWith('wss://'))
        .toList(growable: false);

    return parsed.isEmpty ? defaultRelays : parsed;
  }
}

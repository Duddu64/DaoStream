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

  // NIP-22 / NIP-56 / NIP-32 / NIP-57 / NIP-71 / NIP-88
  static const int video = 21;
  static const int shortVideo = 22;
  static const int pollResponse = 1018;
  static const int poll = 1068;
  static const int comment = 1111;
  static const int report = 1984;
  static const int label = 1985;
  static const int zapRequest = 9734;
  static const int zapReceipt = 9735;

  // NIP-51 / NIP-65 / NIP-46 / BUD-01/02/03
  static const int muteList = 10000;
  static const int relayList = 10002;
  static const int bookmarkList = 10003;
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
  static const int daoStreamTheme = 35004;
}

abstract final class DaoStreamSchemas {
  static const String workV1 = 'daostream.work.v1';
  static const String chapterV1 = 'daostream.chapter.v1';
  static const String reviewV1 = 'daostream.review.v1';
  static const String progressV1 = 'daostream.progress.v1';
  static const String themeV1 = 'daostream.theme.v1';
}

abstract final class DaoStreamCurators {
  static const String _envCurators = String.fromEnvironment(
    'DAOSTREAM_CURATOR_PUBKEYS',
  );

  /// Bot Curador oficial do DaoStream
  /// (`npub1dsqkhay08ec2vvwn3xrt7mhxm0wx55v7pr8vhppkq3tyjm9a3wws28ujt9`).
  static const String officialBotPubKeyHex =
      '6c016bf48f3e70a631d38986bf6ee6dbdc6a519e08cecb84360456496cbd8b9d';

  static const Set<String> defaultCuratorPubKeys = <String>{
    officialBotPubKeyHex,
  };

  static Set<String> resolveTrustedCurators({String? overrideCsv}) {
    final raw = overrideCsv ?? _envCurators;
    if (raw.trim().isEmpty) {
      return defaultCuratorPubKeys;
    }

    final parsed = raw
        .split(',')
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.length == 64 && RegExp(r'^[0-9a-f]{64}$').hasMatch(e))
        .toSet();

    return parsed.isEmpty ? defaultCuratorPubKeys : Set.unmodifiable(parsed);
  }

  static bool isOfficialCurator(String pubKeyHex) {
    final normalized = pubKeyHex.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return resolveTrustedCurators().contains(normalized);
  }
}

abstract final class NostrRelayConfig {
  static const String _envRelays = String.fromEnvironment('NOSTR_RELAYS');

  /// Lista padrão de relays públicos ativos (rápidos e 24/7).
  /// Quando o relay privado dedicado estiver publicado no DNS, sobrescreva via
  /// `--dart-define=NOSTR_RELAYS=wss://seu-relay.tld,wss://relay.primal.net`.
  static const List<String> defaultRelays = <String>[
    'wss://relay.primal.net',
    'wss://nos.lol',
    'wss://nostr.mom',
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

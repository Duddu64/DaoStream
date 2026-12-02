enum RelayStatus { connected, disconnected, connecting, error }

class RelayEntity {
  final String url;
  final bool isReadEnabled;
  final bool isWriteEnabled;
  final RelayStatus status;

  const RelayEntity({
    required this.url,
    this.isReadEnabled = true,
    this.isWriteEnabled = true,
    this.status = RelayStatus.disconnected,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelayEntity &&
          url == other.url &&
          isReadEnabled == other.isReadEnabled &&
          isWriteEnabled == other.isWriteEnabled;

  @override
  int get hashCode => Object.hash(url, isReadEnabled, isWriteEnabled);
}

/// Metadados de lista de relays do usuário segundo NIP-65 (`kind: 10002`).
class RelayListEntity {
  final String ownerPubKey;
  final List<RelayEntity> relays;
  final DateTime updatedAt;

  const RelayListEntity({
    required this.ownerPubKey,
    required this.relays,
    required this.updatedAt,
  });

  List<String> get readRelays => relays
      .where((r) => r.isReadEnabled)
      .map((r) => r.url)
      .toList(growable: false);

  List<String> get writeRelays => relays
      .where((r) => r.isWriteEnabled)
      .map((r) => r.url)
      .toList(growable: false);
}

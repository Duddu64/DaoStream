class FollowContact {
  final String pubKey;
  final String? relayHint;
  final String? petname;

  const FollowContact({
    required this.pubKey,
    this.relayHint,
    this.petname,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FollowContact && pubKey == other.pubKey;

  @override
  int get hashCode => pubKey.hashCode;
}

/// Lista de contatos seguidos segundo NIP-02 (`kind: 3`).
class FollowListEntity {
  final String ownerPubKey;
  final List<FollowContact> contacts;
  final DateTime updatedAt;

  const FollowListEntity({
    required this.ownerPubKey,
    this.contacts = const [],
    required this.updatedAt,
  });

  Set<String> get followedPubKeys =>
      contacts.map((c) => c.pubKey.toLowerCase()).toSet();

  bool isFollowing(String pubKey) =>
      followedPubKeys.contains(pubKey.toLowerCase());
}

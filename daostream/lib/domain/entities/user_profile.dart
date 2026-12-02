class UserProfileEntity {
  final String pubKey;
  final String name;
  final String? displayName;
  final String? about;
  final String? pictureUrl;
  final String? bannerUrl;
  final String? nip05;
  final bool nip05Verified;
  final String? lud16;
  final String? website;
  final DateTime? updatedAt;

  const UserProfileEntity({
    required this.pubKey,
    required this.name,
    this.displayName,
    this.about,
    this.pictureUrl,
    this.bannerUrl,
    this.nip05,
    this.nip05Verified = false,
    this.lud16,
    this.website,
    this.updatedAt,
  });

  String get preferredName {
    if (displayName != null && displayName!.trim().isNotEmpty) {
      return displayName!.trim();
    }
    if (name.trim().isNotEmpty) return name.trim();
    return pubKey;
  }

  UserProfileEntity copyWith({
    String? name,
    String? displayName,
    String? about,
    String? pictureUrl,
    String? bannerUrl,
    String? nip05,
    bool? nip05Verified,
    String? lud16,
    String? website,
    DateTime? updatedAt,
  }) {
    return UserProfileEntity(
      pubKey: pubKey,
      name: name ?? this.name,
      displayName: displayName ?? this.displayName,
      about: about ?? this.about,
      pictureUrl: pictureUrl ?? this.pictureUrl,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      nip05: nip05 ?? this.nip05,
      nip05Verified: nip05Verified ?? this.nip05Verified,
      lud16: lud16 ?? this.lud16,
      website: website ?? this.website,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserProfileEntity &&
          pubKey == other.pubKey &&
          name == other.name &&
          displayName == other.displayName &&
          nip05 == other.nip05 &&
          nip05Verified == other.nip05Verified &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
    pubKey,
    name,
    displayName,
    nip05,
    nip05Verified,
    updatedAt,
  );
}

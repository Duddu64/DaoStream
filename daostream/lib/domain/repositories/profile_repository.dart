import '../entities/user_profile.dart';

abstract interface class IProfileRepository {
  UserProfileEntity? getCachedProfile(String pubkey);

  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys);

  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile);
}

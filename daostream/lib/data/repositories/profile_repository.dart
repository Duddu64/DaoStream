import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/repositories/profile_repository.dart';
import '../datasources/local_event_store.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/profile_mapper.dart';
import '../services/nip05_verifier.dart';

class ProfileRepository implements IProfileRepository {
  final INostrDataSource _nostrDataSource;
  final ILocalEventStore _localStore;
  final Nip05Verifier _nip05Verifier;
  final ProfileMapper _profileMapper;

  ProfileRepository({
    required INostrDataSource nostrDataSource,
    required ILocalEventStore localStore,
    Nip05Verifier? nip05Verifier,
    ProfileMapper? profileMapper,
  }) : _nostrDataSource = nostrDataSource,
       _localStore = localStore,
       _nip05Verifier = nip05Verifier ?? Nip05Verifier(),
       _profileMapper = profileMapper ?? ProfileMapper();

  @override
  UserProfileEntity? getCachedProfile(String pubkey) =>
      _localStore.getProfile(pubkey);

  @override
  Stream<UserProfileEntity> watchProfiles(List<String> pubkeys) async* {
    final normalized = pubkeys
        .map((p) => p.trim().toLowerCase())
        .where(isValidHex64)
        .toSet()
        .toList(growable: false);

    if (normalized.isEmpty) return;

    // 1. Offline-first: emite perfis já em cache imediatamente.
    for (final pk in normalized) {
      final cached = _localStore.getProfile(pk);
      if (cached != null) yield cached;
    }

    await _nostrDataSource.initRelays();

    // 2. Sincroniza atualizações `kind: 0` via relays.
    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.metadata],
        authors: normalized,
        limit: normalized.length,
      ),
    ])) {
      final stored = _localStore.upsertEvent(event);
      if (!stored) continue;
      final profile =
          _localStore.getProfile(event.pubkey) ??
          _profileMapper.tryFromNostrEvent(event);
      if (profile != null) yield profile;
    }
  }

  @override
  Future<UserProfileEntity> verifyNip05(UserProfileEntity profile) async {
    final nip05 = profile.nip05;
    if (nip05 == null || nip05.isEmpty) return profile;

    final result = await _nip05Verifier.verify(
      nip05: nip05,
      expectedPubKey: profile.pubKey,
    );
    return profile.copyWith(nip05Verified: result.isVerified);
  }
}

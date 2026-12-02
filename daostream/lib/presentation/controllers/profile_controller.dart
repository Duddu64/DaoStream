import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/network.dart';
import '../../domain/entities/user_profile.dart';

/// Resolve metadados `kind: 0` de um autor (cache local instantâneo + atualização via relays).
final profileByPubKeyProvider = StreamProvider.autoDispose
    .family<UserProfileEntity?, String>((ref, pubkey) async* {
      final repo = ref.watch(profileRepositoryProvider);
      final cached = repo.getCachedProfile(pubkey);
      yield cached;

      try {
        await for (final profile in repo.watchProfiles([pubkey])) {
          yield profile;
          if (profile.nip05 != null && !profile.nip05Verified) {
            final verified = await repo.verifyNip05(profile);
            if (verified.nip05Verified) {
              yield verified;
            }
          }
        }
      } catch (_) {
        // Fallback silencioso: UI exibe `npub1...` truncado quando relays não respondem.
      }
    });

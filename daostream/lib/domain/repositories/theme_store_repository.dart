import '../../presentation/theme/theme_factory.dart';
import '../entities/community_theme.dart';
import '../services/nostr_signer.dart';

/// Contrato da Loja Comunitária de Temas via NOSTR (`kind: 35004`).
abstract class IThemeStoreRepository {
  Stream<CommunityThemeEntity> listenToCommunityThemes({
    int limit = 60,
    List<String>? tags,
  });

  Future<CommunityThemeEntity> publishTheme({
    required NostrSigner signer,
    required String slug,
    required String name,
    required String description,
    required DaoThemeConfig config,
    List<String> tags = const [],
  });
}

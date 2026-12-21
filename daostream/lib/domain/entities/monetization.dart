import '../../core/nostr/nostr_parsers.dart';

/// Planos suportados na arquitetura híbrida de monetização do DaoStream.
enum PlanTier {
  free(
    id: 'free',
    displayName: 'Gratuito',
    monthlyPriceLabel: 'R\$ 0/mês',
    adsEnabledByDefault: true,
    maxOfflineChapters: null,
    hasSupporterBadge: false,
    unlocksFullThemeFactory: false,
  ),
  plus(
    id: 'plus',
    displayName: 'DaoStream Plus',
    monthlyPriceLabel: 'R\$ 9,90/mês',
    adsEnabledByDefault: false,
    maxOfflineChapters: null,
    hasSupporterBadge: true,
    unlocksFullThemeFactory: true,
  ),
  pro(
    id: 'pro',
    displayName: 'DaoStream Pro',
    monthlyPriceLabel: 'R\$ 19,90/mês',
    adsEnabledByDefault: false,
    maxOfflineChapters: null,
    hasSupporterBadge: true,
    unlocksFullThemeFactory: true,
  );

  final String id;
  final String displayName;
  final String monthlyPriceLabel;
  final bool adsEnabledByDefault;

  /// `null` significa downloads offline ilimitados.
  /// Por política do DaoStream, leitura e capítulos nunca são limitados por plano.
  final int? maxOfflineChapters;
  final bool hasSupporterBadge;
  final bool unlocksFullThemeFactory;

  const PlanTier({
    required this.id,
    required this.displayName,
    required this.monthlyPriceLabel,
    required this.adsEnabledByDefault,
    required this.maxOfflineChapters,
    required this.hasSupporterBadge,
    required this.unlocksFullThemeFactory,
  });

  static PlanTier fromId(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final tier in PlanTier.values) {
      if (tier.id == norm) return tier;
    }
    return PlanTier.free;
  }
}

/// Estado de assinatura / direitos do usuário sincronizado com o Gateway
/// (Cloudflare Worker + D1, Google Play Billing ou Lightning).
class UserEntitlement {
  final PlanTier tier;
  final bool adsEnabled;
  final int adFrequencyPosts;
  final DateTime? expiresAt;
  final String source;

  const UserEntitlement({
    this.tier = PlanTier.free,
    this.adsEnabled = true,
    this.adFrequencyPosts = 6,
    this.expiresAt,
    this.source = 'local',
  });

  bool get isPaid => tier != PlanTier.free && !isExpired;

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now().toUtc());

  bool get shouldShowAds => adsEnabled && !isPaid;

  factory UserEntitlement.fromJson(Map<String, dynamic> json) {
    final rawTier = PlanTier.fromId(json['tier'] as String?);
    final rawExpires = json['expires_at'];
    final expiresAt = rawExpires is String
        ? DateTime.tryParse(rawExpires)?.toUtc()
        : null;
    final expired =
        expiresAt != null && expiresAt.isBefore(DateTime.now().toUtc());
    final effectiveTier = expired ? PlanTier.free : rawTier;
    final rawAds = json['ads_enabled'];
    final adsEnabled = rawAds is bool
        ? rawAds
        : effectiveTier.adsEnabledByDefault;
    final freqRaw = json['ad_frequency_posts'];
    final freq = freqRaw is num ? freqRaw.toInt().clamp(3, 30) : 6;

    return UserEntitlement(
      tier: effectiveTier,
      adsEnabled: adsEnabled,
      adFrequencyPosts: freq,
      expiresAt: expiresAt,
      source: (json['source'] as String?)?.trim().isNotEmpty == true
          ? (json['source'] as String).trim()
          : 'gateway',
    );
  }
}

/// Posições não-intrusivas de anúncios na rede DaoStream.
enum AdPlacement {
  feedInline('feed_inline'),
  readerChapterEnd('reader_chapter_end'),
  catalogBanner('catalog_banner');

  final String wireName;
  const AdPlacement(this.wireName);

  static AdPlacement fromWire(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final p in AdPlacement.values) {
      if (p.wireName == norm) return p;
    }
    return AdPlacement.feedInline;
  }
}

/// Card nativo / patrocinado / afiliado validado com URLs estritamente `https://`.
class NativeAdItem {
  final String id;
  final AdPlacement placement;
  final String title;
  final String subtitle;
  final String ctaLabel;
  final String targetUrl;
  final String? imageUrl;
  final String sponsorName;
  final String badgeText;

  const NativeAdItem({
    required this.id,
    required this.placement,
    required this.title,
    required this.subtitle,
    required this.ctaLabel,
    required this.targetUrl,
    this.imageUrl,
    this.sponsorName = 'DaoStream',
    this.badgeText = 'Patrocinado',
  });

  static NativeAdItem? tryFromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final title = (json['title'] as String?)?.trim() ?? '';
    final targetUrl = NostrUrlValidator.sanitizeHttpsUrl(
      json['target_url'] as String?,
    );
    if (id.isEmpty || title.isEmpty || targetUrl == null) return null;

    final imageUrl = NostrUrlValidator.sanitizeHttpsUrl(
      json['image_url'] as String?,
    );
    final subtitle = (json['subtitle'] as String?)?.trim() ?? '';
    final ctaLabel = (json['cta_label'] as String?)?.trim();
    final sponsor = (json['sponsor_name'] as String?)?.trim();
    final badge = (json['badge_text'] as String?)?.trim();

    return NativeAdItem(
      id: id,
      placement: AdPlacement.fromWire(json['placement'] as String?),
      title: title,
      subtitle: subtitle,
      ctaLabel: ctaLabel != null && ctaLabel.isNotEmpty ? ctaLabel : 'Saiba mais',
      targetUrl: targetUrl,
      imageUrl: imageUrl,
      sponsorName: sponsor != null && sponsor.isNotEmpty ? sponsor : 'Parceiro',
      badgeText: badge != null && badge.isNotEmpty ? badge : 'Patrocinado',
    );
  }
}

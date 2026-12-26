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

/// Provedores de SDK de anúncios controlados remotamente pelo Gateway (kill-switch).
enum SdkAdProviderType {
  none('none'),
  startio('startio'),
  unity('unity'),
  auto('auto');

  final String wireName;
  const SdkAdProviderType(this.wireName);

  static SdkAdProviderType fromWire(String? raw) {
    final norm = (raw ?? 'none').trim().toLowerCase();
    for (final v in SdkAdProviderType.values) {
      if (v.wireName == norm) return v;
    }
    return SdkAdProviderType.none;
  }
}

/// Configuração remota de anúncios SDK vinda do Cloudflare Worker (`/v1/session`).
class SdkAdsRemoteConfig {
  final SdkAdProviderType provider;
  final bool testMode;
  final int interstitialCooldownMin;
  final int chaptersPerInterstitial;
  final int rewardedAdFreeMinutes;

  const SdkAdsRemoteConfig({
    this.provider = SdkAdProviderType.none,
    this.testMode = false,
    this.interstitialCooldownMin = 10,
    this.chaptersPerInterstitial = 3,
    this.rewardedAdFreeMinutes = 120,
  });

  bool get isEnabled => provider != SdkAdProviderType.none;

  factory SdkAdsRemoteConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const SdkAdsRemoteConfig();
    final cooldown = (json['interstitial_cooldown_min'] as num?)?.toInt() ?? 10;
    final chaps = (json['chapters_per_interstitial'] as num?)?.toInt() ?? 3;
    final rewarded = (json['rewarded_ad_free_minutes'] as num?)?.toInt() ?? 120;
    return SdkAdsRemoteConfig(
      provider: SdkAdProviderType.fromWire(json['provider'] as String?),
      testMode: json['test_mode'] == true,
      interstitialCooldownMin: cooldown.clamp(1, 120),
      chaptersPerInterstitial: chaps.clamp(1, 20),
      rewardedAdFreeMinutes: rewarded.clamp(15, 1440),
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

/// Card nativo / patrocinado / afiliado / House Ad interno validado.
///
/// URLs externas exigem estritamente `https://`. House Ads internos usam
/// [internalAction] (`'open_plans'` ou `'open_support_creators'`) para navegar
/// dentro do app sem sair para o navegador.
class NativeAdItem {
  static const String actionOpenPlans = 'open_plans';
  static const String actionOpenSupportCreators = 'open_support_creators';

  final String id;
  final AdPlacement placement;
  final String title;
  final String subtitle;
  final String ctaLabel;
  final String targetUrl;
  final String? imageUrl;
  final String sponsorName;
  final String badgeText;
  final String? workTag;
  final String? internalAction;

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
    this.workTag,
    this.internalAction,
  });

  bool get isInternalHouseAd =>
      internalAction != null && internalAction!.isNotEmpty;

  static NativeAdItem? tryFromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final title = (json['title'] as String?)?.trim() ?? '';
    final rawAction = (json['internal_action'] as String?)?.trim();
    final safeAction =
        (rawAction == actionOpenPlans || rawAction == actionOpenSupportCreators)
        ? rawAction
        : null;
    final targetUrl = NostrUrlValidator.sanitizeHttpsUrl(
      json['target_url'] as String?,
    );
    if (id.isEmpty || title.isEmpty) return null;
    if (safeAction == null && targetUrl == null) return null;

    final imageUrl = NostrUrlValidator.sanitizeHttpsUrl(
      json['image_url'] as String?,
    );
    final subtitle = (json['subtitle'] as String?)?.trim() ?? '';
    final ctaLabel = (json['cta_label'] as String?)?.trim();
    final sponsor = (json['sponsor_name'] as String?)?.trim();
    final badge = (json['badge_text'] as String?)?.trim();
    final workTag = (json['work_tag'] as String?)?.trim().toLowerCase();

    return NativeAdItem(
      id: id,
      placement: AdPlacement.fromWire(json['placement'] as String?),
      title: title,
      subtitle: subtitle,
      ctaLabel: ctaLabel != null && ctaLabel.isNotEmpty ? ctaLabel : 'Saiba mais',
      targetUrl: targetUrl ?? '',
      imageUrl: imageUrl,
      sponsorName: sponsor != null && sponsor.isNotEmpty ? sponsor : 'Parceiro',
      badgeText: badge != null && badge.isNotEmpty ? badge : 'Patrocinado',
      workTag: workTag != null && workTag.isNotEmpty ? workTag : null,
      internalAction: safeAction,
    );
  }
}

/// Motor de seleção em cascata (sem SDK externo, zero latência por capítulo):
/// 1. Campanha paga/afiliada específica para a obra (`work_tag == workSlug`);
/// 2. Card automático Amazon Associados gerado pelo título da obra (`affiliateAmazonTag`);
/// 3. Campanha geral ativa do D1 rotacionada por [rotationSeed];
/// 4. House Ad interno promovendo DaoStream Plus ou Zaps diretos a criadores.
abstract final class ContextualAdResolver {
  static NativeAdItem? buildContextualAmazonAd({
    required String workTitle,
    String? workSlug,
    required AdPlacement placement,
    required String? affiliateAmazonTag,
  }) {
    final tag = (affiliateAmazonTag ?? '').trim();
    final title = workTitle.trim();
    if (tag.isEmpty || title.isEmpty) return null;

    final slugSource = (workSlug != null && workSlug.trim().isNotEmpty)
        ? workSlug.trim()
        : title;
    final safeSlug = slugSource
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final clippedSlug = safeSlug.length > 48
        ? safeSlug.substring(0, 48)
        : (safeSlug.isEmpty ? 'work' : safeSlug);
    final query = Uri.encodeQueryComponent('$title manga');
    final encodedTag = Uri.encodeQueryComponent(tag);

    return NativeAdItem(
      id: 'aff-amz-$clippedSlug',
      placement: placement,
      title: 'Colecione $title físico',
      subtitle:
          'Encontre volumes oficiais na Amazon e apoie a obra e o DaoStream.',
      ctaLabel: 'Ver na Amazon',
      targetUrl: 'https://www.amazon.com.br/s?k=$query&tag=$encodedTag',
      sponsorName: 'Amazon Associados',
      badgeText: 'Afiliado',
      workTag: workSlug?.trim().toLowerCase(),
    );
  }

  static List<NativeAdItem> buildHouseAds(AdPlacement placement) {
    return <NativeAdItem>[
      NativeAdItem(
        id: 'house-plus-${placement.wireName}',
        placement: placement,
        title: 'Leia sem anúncios com o DaoStream Plus',
        subtitle:
            'Zero anúncios no Feed e no Leitor, wallpaper customizado no Theme Factory e selo de apoiador.',
        ctaLabel: 'Conhecer Plus',
        targetUrl: '',
        sponsorName: 'DaoStream Plus',
        badgeText: 'DaoStream',
        internalAction: NativeAdItem.actionOpenPlans,
      ),
      NativeAdItem(
        id: 'house-zaps-${placement.wireName}',
        placement: placement,
        title: 'Apoie criadores direto via Zaps (NIP-57)',
        subtitle:
            'Envie satoshis 100% direto para a carteira Lightning dos autores e tradutores.',
        ctaLabel: 'Ver criadores',
        targetUrl: '',
        sponsorName: 'Comunidade NOSTR',
        badgeText: 'Zaps',
        internalAction: NativeAdItem.actionOpenSupportCreators,
      ),
    ];
  }

  static NativeAdItem? resolve({
    required AdPlacement placement,
    required List<NativeAdItem> pool,
    String? workSlug,
    String? workTitle,
    String? affiliateAmazonTag,
    int rotationSeed = 0,
    bool allowHouseFallback = true,
  }) {
    final normSlug = (workSlug ?? '').trim().toLowerCase();

    // 1) Campanha específica para esta obra no D1
    if (normSlug.isNotEmpty) {
      final workSpecific = pool
          .where((a) => !a.isInternalHouseAd && a.workTag == normSlug)
          .toList(growable: false);
      if (workSpecific.isNotEmpty) {
        return workSpecific[rotationSeed.abs() % workSpecific.length];
      }
    }

    // 2) Card contextual automático Amazon Associados (quando tag estiver ativa)
    if (workTitle != null && workTitle.trim().isNotEmpty) {
      final amazonAd = buildContextualAmazonAd(
        workTitle: workTitle,
        workSlug: normSlug.isEmpty ? null : normSlug,
        placement: placement,
        affiliateAmazonTag: affiliateAmazonTag,
      );
      if (amazonAd != null) return amazonAd;
    }

    // 3) Campanha geral ativa do D1 (rotacionada para evitar cegueira de banner)
    final general = pool
        .where((a) => !a.isInternalHouseAd && (a.workTag == null || a.workTag!.isEmpty))
        .toList(growable: false);
    if (general.isNotEmpty) {
      return general[rotationSeed.abs() % general.length];
    }

    // 4) House Ad interno (conversão Free -> Plus / Zaps)
    if (!allowHouseFallback) return null;
    final housePool = pool.where((a) => a.isInternalHouseAd).toList(growable: false);
    final effectiveHouse = housePool.isNotEmpty
        ? housePool
        : buildHouseAds(placement);
    return effectiveHouse[rotationSeed.abs() % effectiveHouse.length];
  }
}

/// Registro administrativo de campanha (`native_ads` + métricas 30d).
class AdminAdRecord {
  final String id;
  final AdPlacement placement;
  final String title;
  final String subtitle;
  final String ctaLabel;
  final String targetUrl;
  final String? imageUrl;
  final String sponsorName;
  final String badgeText;
  final String? workTag;
  final int priority;
  final bool active;
  final int impressions30d;
  final int clicks30d;

  const AdminAdRecord({
    required this.id,
    required this.placement,
    required this.title,
    this.subtitle = '',
    this.ctaLabel = 'Saiba mais',
    required this.targetUrl,
    this.imageUrl,
    this.sponsorName = 'Parceiro',
    this.badgeText = 'Patrocinado',
    this.workTag,
    this.priority = 10,
    this.active = true,
    this.impressions30d = 0,
    this.clicks30d = 0,
  });

  double get ctrPercent =>
      impressions30d > 0 ? (clicks30d / impressions30d) * 100.0 : 0.0;

  AdminAdRecord copyWith({
    AdPlacement? placement,
    String? title,
    String? subtitle,
    String? ctaLabel,
    String? targetUrl,
    String? imageUrl,
    bool clearImageUrl = false,
    String? sponsorName,
    String? badgeText,
    String? workTag,
    bool clearWorkTag = false,
    int? priority,
    bool? active,
  }) => AdminAdRecord(
    id: id,
    placement: placement ?? this.placement,
    title: title ?? this.title,
    subtitle: subtitle ?? this.subtitle,
    ctaLabel: ctaLabel ?? this.ctaLabel,
    targetUrl: targetUrl ?? this.targetUrl,
    imageUrl: clearImageUrl ? null : (imageUrl ?? this.imageUrl),
    sponsorName: sponsorName ?? this.sponsorName,
    badgeText: badgeText ?? this.badgeText,
    workTag: clearWorkTag ? null : (workTag ?? this.workTag),
    priority: priority ?? this.priority,
    active: active ?? this.active,
    impressions30d: impressions30d,
    clicks30d: clicks30d,
  );

  Map<String, dynamic> toRequestJson() => <String, dynamic>{
    'id': id,
    'placement': placement.wireName,
    'title': title,
    'subtitle': subtitle,
    'cta_label': ctaLabel,
    'target_url': targetUrl,
    if (imageUrl != null && imageUrl!.trim().isNotEmpty)
      'image_url': imageUrl!.trim(),
    'sponsor_name': sponsorName,
    'badge_text': badgeText,
    if (workTag != null && workTag!.trim().isNotEmpty)
      'work_tag': workTag!.trim().toLowerCase(),
    'priority': priority,
    'active': active,
  };

  factory AdminAdRecord.fromJson(Map<String, dynamic> json) => AdminAdRecord(
    id: (json['id'] as String?)?.trim() ?? '',
    placement: AdPlacement.fromWire(json['placement'] as String?),
    title: (json['title'] as String?)?.trim() ?? '',
    subtitle: (json['subtitle'] as String?)?.trim() ?? '',
    ctaLabel: (json['cta_label'] as String?)?.trim() ?? 'Saiba mais',
    targetUrl: (json['target_url'] as String?)?.trim() ?? '',
    imageUrl: (json['image_url'] as String?)?.trim(),
    sponsorName: (json['sponsor_name'] as String?)?.trim() ?? 'Parceiro',
    badgeText: (json['badge_text'] as String?)?.trim() ?? 'Patrocinado',
    workTag: (json['work_tag'] as String?)?.trim(),
    priority: (json['priority'] as num?)?.toInt() ?? 0,
    active: json['active'] != false && json['active'] != 0,
    impressions30d: (json['impressions_30d'] as num?)?.toInt() ?? 0,
    clicks30d: (json['clicks_30d'] as num?)?.toInt() ?? 0,
  );
}

/// Snapshot retornado por `GET /v1/admin/overview` (autenticado via NIP-98).
class AdminOverviewSnapshot {
  final int activeSubscribers;
  final int totalImpressions30d;
  final int totalClicks30d;
  final String affiliateAmazonTag;
  final int adFrequencyPosts;
  final SdkAdsRemoteConfig sdkAds;
  final List<AdminAdRecord> ads;

  const AdminOverviewSnapshot({
    this.activeSubscribers = 0,
    this.totalImpressions30d = 0,
    this.totalClicks30d = 0,
    this.affiliateAmazonTag = '',
    this.adFrequencyPosts = 6,
    this.sdkAds = const SdkAdsRemoteConfig(),
    this.ads = const <AdminAdRecord>[],
  });

  double get averageCtrPercent => totalImpressions30d > 0
      ? (totalClicks30d / totalImpressions30d) * 100.0
      : 0.0;

  factory AdminOverviewSnapshot.fromJson(Map<String, dynamic> json) {
    final settings = json['settings'] is Map<String, dynamic>
        ? json['settings'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final rawAds = json['ads'] is List ? json['ads'] as List : const [];
    final ads = <AdminAdRecord>[];
    for (final item in rawAds) {
      if (item is Map<String, dynamic>) {
        ads.add(AdminAdRecord.fromJson(item));
      }
    }
    return AdminOverviewSnapshot(
      activeSubscribers: (json['active_subscribers'] as num?)?.toInt() ?? 0,
      totalImpressions30d: (json['total_impressions_30d'] as num?)?.toInt() ?? 0,
      totalClicks30d: (json['total_clicks_30d'] as num?)?.toInt() ?? 0,
      affiliateAmazonTag:
          (settings['affiliate_amazon_tag'] as String?)?.trim() ?? '',
      adFrequencyPosts: (settings['ad_frequency_posts'] as num?)?.toInt() ?? 6,
      sdkAds: SdkAdsRemoteConfig(
        provider: SdkAdProviderType.fromWire(
          settings['sdk_ad_provider'] as String?,
        ),
        testMode:
            settings['sdk_test_mode'] == true ||
            settings['sdk_test_mode']?.toString().toLowerCase() == 'true',
        interstitialCooldownMin:
            ((settings['sdk_interstitial_cooldown_min'] as num?)?.toInt() ?? 10)
                .clamp(1, 120),
        chaptersPerInterstitial:
            ((settings['sdk_chapters_per_interstitial'] as num?)?.toInt() ?? 3)
                .clamp(1, 20),
        rewardedAdFreeMinutes:
            ((settings['sdk_rewarded_ad_free_minutes'] as num?)?.toInt() ?? 120)
                .clamp(15, 1440),
      ),
      ads: List<AdminAdRecord>.unmodifiable(ads),
    );
  }
}

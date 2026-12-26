/**
 * Motor de Anúncios Nativos, Afiliados Contextuais, House Ads,
 * Tracking Privacy-First (D1) e Painel Admin NIP-98.
 */

const HEX64_RE = /^[0-9a-f]{64}$/;
const BECH32_CHARSET = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';
const VALID_PLACEMENTS = new Set([
  'feed_inline',
  'reader_chapter_end',
  'catalog_banner',
]);
const VALID_EVENT_TYPES = new Set(['impression', 'click']);
const VALID_SDK_PROVIDERS = new Set(['none', 'startio', 'unity', 'auto']);

export function normalizeSdkProvider(raw) {
  const norm = String(raw || 'none').trim().toLowerCase();
  return VALID_SDK_PROVIDERS.has(norm) ? norm : 'none';
}

export function isSafeHttpsUrl(raw) {
  try {
    const u = new URL(String(raw || '').trim());
    return u.protocol === 'https:' && Boolean(u.hostname);
  } catch {
    return false;
  }
}

/**
 * Decodifica uma chave pública Bech32 (`npub1...`) para hex de 64 caracteres,
 * permitindo configurar `ADMIN_PUBKEYS` tanto em hex quanto em `npub1...`.
 */
export function decodeNpubToHex(raw) {
  const s = String(raw || '').trim().toLowerCase();
  if (!s.startsWith('npub1') || s.length < 12) return null;
  const dataPart = s.slice(5, -6);
  const values = [];
  for (const ch of dataPart) {
    const idx = BECH32_CHARSET.indexOf(ch);
    if (idx < 0) return null;
    values.push(idx);
  }
  let acc = 0;
  let bits = 0;
  const out = [];
  for (const v of values) {
    acc = (acc << 5) | v;
    bits += 5;
    while (bits >= 8) {
      bits -= 8;
      out.push((acc >> bits) & 0xff);
    }
  }
  if (out.length !== 32) return null;
  return out.map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function parseAdminPubkeys(env = {}) {
  const raw = String(env.ADMIN_PUBKEYS || '').trim();
  if (!raw) return new Set();
  const out = new Set();
  for (const part of raw.split(',')) {
    const pk = part.trim().toLowerCase();
    if (HEX64_RE.test(pk)) {
      out.add(pk);
    } else if (pk.startsWith('npub1')) {
      const decoded = decodeNpubToHex(pk);
      if (decoded && HEX64_RE.test(decoded)) out.add(decoded);
    }
  }
  return out;
}

export function isAdminPubkey(pubkeyHex, env = {}) {
  const pk = String(pubkeyHex || '').trim().toLowerCase();
  if (!HEX64_RE.test(pk)) return false;
  return parseAdminPubkeys(env).has(pk);
}

/**
 * Carrega configurações dinâmicas do D1 (`gateway_settings`) com fallback para `env`.
 */
export async function loadGatewaySettings(env = {}) {
  const settings = {
    affiliate_amazon_tag: String(env.AFFILIATE_AMAZON_TAG || '').trim(),
    ad_frequency_posts: Number(env.AD_FREQUENCY_POSTS || 6),
    sdk_ad_provider: normalizeSdkProvider(env.SDK_AD_PROVIDER || 'none'),
    sdk_test_mode: String(env.SDK_TEST_MODE || 'false').trim().toLowerCase() === 'true',
    sdk_interstitial_cooldown_min: Number(env.SDK_INTERSTITIAL_COOLDOWN_MIN || 10),
    sdk_chapters_per_interstitial: Number(env.SDK_CHAPTERS_PER_INTERSTITIAL || 3),
    sdk_rewarded_ad_free_minutes: Number(env.SDK_REWARDED_AD_FREE_MINUTES || 120),
  };

  if (env.DB) {
    try {
      const { results } = await env.DB.prepare(
        'SELECT key, value FROM gateway_settings',
      ).all();
      for (const row of results || []) {
        if (row.key === 'affiliate_amazon_tag') {
          settings.affiliate_amazon_tag = String(row.value || '').trim();
        } else if (row.key === 'ad_frequency_posts') {
          const parsed = Number(row.value);
          if (Number.isFinite(parsed) && parsed >= 3 && parsed <= 30) {
            settings.ad_frequency_posts = Math.round(parsed);
          }
        } else if (row.key === 'sdk_ad_provider') {
          settings.sdk_ad_provider = normalizeSdkProvider(row.value);
        } else if (row.key === 'sdk_test_mode') {
          settings.sdk_test_mode = String(row.value || '').trim().toLowerCase() === 'true';
        } else if (row.key === 'sdk_interstitial_cooldown_min') {
          const parsed = Number(row.value);
          if (Number.isFinite(parsed) && parsed >= 1 && parsed <= 120) {
            settings.sdk_interstitial_cooldown_min = Math.round(parsed);
          }
        } else if (row.key === 'sdk_chapters_per_interstitial') {
          const parsed = Number(row.value);
          if (Number.isFinite(parsed) && parsed >= 1 && parsed <= 20) {
            settings.sdk_chapters_per_interstitial = Math.round(parsed);
          }
        } else if (row.key === 'sdk_rewarded_ad_free_minutes') {
          const parsed = Number(row.value);
          if (Number.isFinite(parsed) && parsed >= 15 && parsed <= 1440) {
            settings.sdk_rewarded_ad_free_minutes = Math.round(parsed);
          }
        }
      }
    } catch {
      // Tabela pode ainda não ter sido migrada em ambientes antigos — segue com defaults do env.
    }
  }

  if (!Number.isFinite(settings.ad_frequency_posts) || settings.ad_frequency_posts < 3) {
    settings.ad_frequency_posts = 6;
  }
  if (!Number.isFinite(settings.sdk_interstitial_cooldown_min) || settings.sdk_interstitial_cooldown_min < 1) {
    settings.sdk_interstitial_cooldown_min = 10;
  }
  if (!Number.isFinite(settings.sdk_chapters_per_interstitial) || settings.sdk_chapters_per_interstitial < 1) {
    settings.sdk_chapters_per_interstitial = 3;
  }
  if (!Number.isFinite(settings.sdk_rewarded_ad_free_minutes) || settings.sdk_rewarded_ad_free_minutes < 15) {
    settings.sdk_rewarded_ad_free_minutes = 120;
  }
  return settings;
}

/**
 * Gera um card de Afiliado Contextual Amazon Associados para qualquer obra do catálogo.
 */
export function buildContextualAmazonAd({ workTitle, workSlug, placement, amazonTag }) {
  const tag = String(amazonTag || '').trim();
  const title = String(workTitle || '').trim();
  if (!tag || !title) return null;

  const query = encodeURIComponent(`${title} manga`);
  const safeSlug = String(workSlug || title)
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, '-')
    .slice(0, 48);

  return {
    id: `aff-amz-${safeSlug || 'work'}`,
    placement: VALID_PLACEMENTS.has(placement) ? placement : 'reader_chapter_end',
    title: `Colecione ${title} físico`,
    subtitle: 'Encontre volumes oficiais na Amazon e apoie a obra e o DaoStream.',
    cta_label: 'Ver na Amazon',
    target_url: `https://www.amazon.com.br/s?k=${query}&tag=${encodeURIComponent(tag)}`,
    image_url: null,
    sponsor_name: 'Amazon Associados',
    badge_text: 'Afiliado',
    work_tag: workSlug || null,
    internal_action: null,
  };
}

/**
 * House Ads internos exibidos como fallback para converter usuários Free -> Plus
 * ou incentivar Zaps diretos a criadores sem depender de terceiros.
 */
export function buildHouseAds(placement = 'feed_inline') {
  const p = VALID_PLACEMENTS.has(placement) ? placement : 'feed_inline';
  return [
    {
      id: `house-plus-${p}`,
      placement: p,
      title: 'Leia sem anúncios com o DaoStream Plus',
      subtitle:
        'Zero anúncios no Feed e no Leitor, wallpaper customizado no Theme Factory e selo de apoiador.',
      cta_label: 'Conhecer Plus',
      target_url: null,
      image_url: null,
      sponsor_name: 'DaoStream Plus',
      badge_text: 'DaoStream',
      work_tag: null,
      internal_action: 'open_plans',
    },
    {
      id: `house-zaps-${p}`,
      placement: p,
      title: 'Apoie criadores direto via Zaps (NIP-57)',
      subtitle:
        'Envie satoshis 100% direto para a carteira Lightning dos autores e tradutores da comunidade.',
      cta_label: 'Ver criadores',
      target_url: null,
      image_url: null,
      sponsor_name: 'Comunidade NOSTR',
      badge_text: 'Zaps',
      work_tag: null,
      internal_action: 'open_support_creators',
    },
  ];
}

/**
 * Registra métrica agregada diária (impressão ou clique) sem armazenar dados pessoais.
 */
export async function recordAdMetric(env, { adId, placement, eventType, dateIso }) {
  const cleanId = String(adId || '').trim().slice(0, 80);
  const cleanPlacement = String(placement || '').trim();
  const cleanEvent = String(eventType || '').trim().toLowerCase();

  if (!cleanId || !VALID_PLACEMENTS.has(cleanPlacement) || !VALID_EVENT_TYPES.has(cleanEvent)) {
    return { ok: false, reason: 'invalid_metric_payload' };
  }

  const metricDate = (dateIso || new Date().toISOString()).slice(0, 10);
  const incImp = cleanEvent === 'impression' ? 1 : 0;
  const incClick = cleanEvent === 'click' ? 1 : 0;

  if (env.DB) {
    await env.DB.prepare(
      `INSERT INTO ad_metrics_daily (ad_id, metric_date, placement, impressions, clicks)
       VALUES (?1, ?2, ?3, ?4, ?5)
       ON CONFLICT(ad_id, metric_date, placement) DO UPDATE SET
         impressions = impressions + excluded.impressions,
         clicks = clicks + excluded.clicks`,
    )
      .bind(cleanId, metricDate, cleanPlacement, incImp, incClick)
      .run();
  }

  return { ok: true, ad_id: cleanId, metric_date: metricDate, event: cleanEvent };
}

/**
 * Valida e sanitiza payload de criação/edição de campanha no Painel Admin.
 */
export function validateAdminAdPayload(body) {
  if (!body || typeof body !== 'object') {
    return { ok: false, reason: 'invalid_json' };
  }

  const id = String(body.id || '').trim().slice(0, 64);
  const placement = String(body.placement || 'feed_inline').trim();
  const title = String(body.title || '').trim().slice(0, 120);
  const subtitle = String(body.subtitle || '').trim().slice(0, 240);
  const ctaLabel = String(body.cta_label || 'Saiba mais').trim().slice(0, 40) || 'Saiba mais';
  const targetUrl = String(body.target_url || '').trim();
  const imageUrlRaw = body.image_url ? String(body.image_url).trim() : '';
  const sponsorName = String(body.sponsor_name || 'Parceiro').trim().slice(0, 60) || 'Parceiro';
  const badgeText = String(body.badge_text || 'Patrocinado').trim().slice(0, 24) || 'Patrocinado';
  const workTag = body.work_tag ? String(body.work_tag).trim().toLowerCase().slice(0, 80) : null;
  const priority = Math.max(-100, Math.min(1000, Math.round(Number(body.priority ?? 10) || 0)));
  const active = body.active === false || body.active === 0 ? 0 : 1;

  if (!id || !/^[a-zA-Z0-9._-]+$/.test(id)) {
    return { ok: false, reason: 'invalid_ad_id' };
  }
  if (!VALID_PLACEMENTS.has(placement)) {
    return { ok: false, reason: 'invalid_placement' };
  }
  if (!title) {
    return { ok: false, reason: 'missing_title' };
  }
  if (!isSafeHttpsUrl(targetUrl)) {
    return { ok: false, reason: 'invalid_target_url_https_required' };
  }
  if (imageUrlRaw && !isSafeHttpsUrl(imageUrlRaw)) {
    return { ok: false, reason: 'invalid_image_url_https_required' };
  }

  return {
    ok: true,
    ad: {
      id,
      placement,
      title,
      subtitle,
      cta_label: ctaLabel,
      target_url: targetUrl,
      image_url: imageUrlRaw || null,
      sponsor_name: sponsorName,
      badge_text: badgeText,
      work_tag: workTag || null,
      priority,
      active,
    },
  };
}

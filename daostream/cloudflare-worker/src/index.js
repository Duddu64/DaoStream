/**
 * DaoStream Gateway — Cloudflare Worker + D1 (Plano Gratuito: 100k req/dia, sem cartão).
 *
 * Responsabilidades unificadas:
 * 1. GET  /health                   -> Health-check sem vazar segredos.
 * 2. GET  /v1/session               -> Valida NIP-98 (kind 27235), consulta plano no D1,
 *                                      entrega chaves rotacionadas (AES-256-GCM), `is_admin` e config de afiliado.
 * 3. GET  /v1/ads                   -> Entrega cards nativos/afiliados/house ads (IAdProvider).
 * 4. POST /v1/ads/track             -> Contabiliza impressões/cliques agregados por dia (privacy-first).
 * 5. POST /v1/checkout              -> Cria preferência Checkout Pro (Mercado Pago) ou usa link estático.
 * 6. POST /v1/webhooks/mercadopago  -> Webhook oficial Mercado Pago (HMAC-SHA256 + verificação /v1/payments/{id}).
 * 7. POST /v1/webhooks/payment      -> Webhook genérico/manual protegido por X-Webhook-Secret.
 * 8. /v1/admin/*                    -> Painel Admin de Anúncios & Métricas protegido por NIP-98 (`ADMIN_PUBKEYS`).
 */

import {
  buildContextualAmazonAd,
  buildHouseAds,
  isAdminPubkey,
  loadGatewaySettings,
  normalizeSdkProvider,
  recordAdMetric,
  validateAdminAdPayload,
} from './ads.js';
import {
  computeNewExpirationIso,
  createMercadoPagoPreference,
  fetchMercadoPagoPayment,
  parseExternalReference,
  verifyMercadoPagoSignature,
} from './mercadopago.js';
import { verifyNip98Request } from './nip98.js';

const HEX64_RE = /^[0-9a-f]{64}$/;

function jsonResponse(body, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'private, no-store',
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-DaoStream-Client',
      'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
      ...extraHeaders,
    },
  });
}

function timingSafeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function parseCatalogKeys(env, isPaidUser) {
  const raw = String(env.CATALOG_KEYS_JSON || '').trim();
  let allKeys = {};
  if (raw) {
    try {
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        allKeys = parsed;
      } else if (typeof parsed === 'string' && parsed.trim()) {
        allKeys = { [env.ACTIVE_CATALOG_KID || '2026-12']: parsed.trim() };
      }
    } catch {
      // Fallback 1: JSON com aspas simples (ex.: {'2026-12':'...'})
      try {
        const normalized = raw.replace(/'/g, '"');
        const parsed = JSON.parse(normalized);
        if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
          allKeys = parsed;
        }
      } catch {
        // Fallback 2: chave Base64 pura de 32 bytes (43–44 chars) colada direto no secret
        const cleaned = raw.replace(/^['"]|['"]$/g, '').trim();
        if (/^[A-Za-z0-9+/=_-]{43,44}$/.test(cleaned)) {
          allKeys = { [env.ACTIVE_CATALOG_KID || '2026-12']: cleaned };
        }
      }
    }
  }

  const filtered = {};
  for (const [kid, b64] of Object.entries(allKeys)) {
    if (typeof kid !== 'string' || typeof b64 !== 'string') continue;
    // Chaves com prefixo `vip-` são entregues somente para assinantes Plus/Pro.
    if (kid.startsWith('vip-') && !isPaidUser) continue;
    filtered[kid] = b64;
  }
  return filtered;
}

async function handleSession(request, env) {
  const auth = await verifyNip98Request(request);
  if (auth.status === 'invalid') {
    return jsonResponse(
      { error: 'invalid_nip98_auth', reason: auth.reason },
      401,
    );
  }
  const pubkey = auth.status === 'valid' ? auth.pubkey : null;
  const settings = await loadGatewaySettings(env);
  const adFreq = settings.ad_frequency_posts;
  const isAdmin = isAdminPubkey(pubkey, env);

  let tier = 'free';
  let adsEnabled = true;
  let expiresAt = null;
  let source = 'gateway';

  if (pubkey && env.DB) {
    const row = await env.DB.prepare(
      'SELECT tier, ads_enabled, expires_at, source FROM entitlements WHERE pubkey_hex = ?1 LIMIT 1',
    )
      .bind(pubkey)
      .first();

    if (row) {
      const expired =
        row.expires_at && new Date(row.expires_at).getTime() < Date.now();
      if (!expired) {
        tier = row.tier || 'free';
        adsEnabled = row.ads_enabled !== 0 && tier === 'free';
        expiresAt = row.expires_at || null;
        source = row.source || 'gateway';
      }
    }
  }

  const isPaid = tier !== 'free';
  const catalogKeys = parseCatalogKeys(env, isPaid);

  return jsonResponse({
    authenticated: Boolean(pubkey),
    is_admin: isAdmin,
    tier,
    ads_enabled: adsEnabled,
    ad_frequency_posts: Number.isFinite(adFreq) ? adFreq : 6,
    affiliate_amazon_tag: settings.affiliate_amazon_tag || null,
    sdk_ads: {
      provider: adsEnabled ? settings.sdk_ad_provider : 'none',
      test_mode: Boolean(settings.sdk_test_mode),
      interstitial_cooldown_min: settings.sdk_interstitial_cooldown_min,
      chapters_per_interstitial: settings.sdk_chapters_per_interstitial,
      rewarded_ad_free_minutes: settings.sdk_rewarded_ad_free_minutes,
    },
    expires_at: expiresAt,
    source,
    active_kid: env.ACTIVE_CATALOG_KID || Object.keys(catalogKeys)[0] || null,
    catalog_keys: catalogKeys,
  });
}

async function handleAds(request, env) {
  const url = new URL(request.url);
  const placement = (url.searchParams.get('placement') || 'feed_inline').trim();
  const workTag = (url.searchParams.get('work') || '').trim().toLowerCase();
  const workTitle = (url.searchParams.get('title') || '').trim();

  let ads = [];
  if (env.DB) {
    const { results } = await env.DB.prepare(
      `SELECT id, placement, title, subtitle, cta_label, target_url, image_url, sponsor_name, badge_text, work_tag
       FROM native_ads
       WHERE placement = ?1 AND active = 1 AND (work_tag IS NULL OR work_tag = '' OR lower(work_tag) = ?2)
       ORDER BY CASE WHEN work_tag IS NOT NULL AND lower(work_tag) = ?2 THEN 0 ELSE 1 END, priority DESC, created_at DESC
       LIMIT 12`,
    )
      .bind(placement, workTag)
      .all();
    ads = results || [];
  }

  // Se o cliente passou o título da obra e há tag Amazon Associados configurada,
  // injeta o card contextual automaticamente caso não haja campanha exclusiva para aquela obra.
  const hasSpecificWorkAd =
    workTag && ads.some((a) => String(a.work_tag || '').toLowerCase() === workTag);
  if (workTitle && !hasSpecificWorkAd) {
    const settings = await loadGatewaySettings(env);
    const contextual = buildContextualAmazonAd({
      workTitle,
      workSlug: workTag || null,
      placement,
      amazonTag: settings.affiliate_amazon_tag,
    });
    if (contextual) {
      ads = [contextual, ...ads];
    }
  }

  // Fallback: se não houver nenhum anúncio pago/afiliado para o slot, entrega House Ads internos.
  if (ads.length === 0) {
    ads = buildHouseAds(placement);
  }

  return jsonResponse({ ads });
}

async function handleTrackAd(request, env) {
  const body = await request.json().catch(() => null);
  if (!body) return jsonResponse({ error: 'invalid_json' }, 400);

  const res = await recordAdMetric(env, {
    adId: body.ad_id,
    placement: body.placement,
    eventType: body.event,
  });
  if (!res.ok) {
    return jsonResponse({ error: res.reason }, 400);
  }
  return jsonResponse(res);
}

async function requireAdmin(request, env) {
  const auth = await verifyNip98Request(request);
  if (auth.status !== 'valid') {
    return {
      ok: false,
      response: jsonResponse(
        { error: 'admin_nip98_required', reason: auth.reason || 'missing_auth' },
        401,
      ),
    };
  }
  if (!isAdminPubkey(auth.pubkey, env)) {
    return {
      ok: false,
      response: jsonResponse({ error: 'forbidden_not_admin' }, 403),
    };
  }
  return { ok: true, pubkey: auth.pubkey };
}

async function handleAdminOverview(request, env) {
  const gate = await requireAdmin(request, env);
  if (!gate.ok) return gate.response;

  const settings = await loadGatewaySettings(env);
  let ads = [];
  let metricsByAd = {};
  let totalImpressions = 0;
  let totalClicks = 0;
  let activeSubscribers = 0;

  if (env.DB) {
    const adsRes = await env.DB.prepare(
      `SELECT id, placement, title, subtitle, cta_label, target_url, image_url, sponsor_name, badge_text, work_tag, priority, active, created_at
       FROM native_ads
       ORDER BY active DESC, priority DESC, created_at DESC
       LIMIT 100`,
    ).all();
    ads = adsRes.results || [];

    try {
      const sinceDate = new Date(Date.now() - 30 * 86400 * 1000)
        .toISOString()
        .slice(0, 10);
      const metricsRes = await env.DB.prepare(
        `SELECT ad_id, SUM(impressions) AS impressions, SUM(clicks) AS clicks
         FROM ad_metrics_daily
         WHERE metric_date >= ?1
         GROUP BY ad_id`,
      )
        .bind(sinceDate)
        .all();
      for (const row of metricsRes.results || []) {
        const imp = Number(row.impressions || 0);
        const clk = Number(row.clicks || 0);
        metricsByAd[row.ad_id] = { impressions: imp, clicks: clk };
        totalImpressions += imp;
        totalClicks += clk;
      }
    } catch {
      // Tabela ad_metrics_daily ainda não criada no D1.
    }

    try {
      const nowIso = new Date().toISOString();
      const subRow = await env.DB.prepare(
        `SELECT COUNT(*) AS cnt
         FROM entitlements
         WHERE tier != 'free' AND (expires_at IS NULL OR expires_at > ?1)`,
      )
        .bind(nowIso)
        .first();
      activeSubscribers = Number(subRow?.cnt || 0);
    } catch {
      activeSubscribers = 0;
    }
  }

  const enrichedAds = ads.map((ad) => {
    const m = metricsByAd[ad.id] || { impressions: 0, clicks: 0 };
    return {
      ...ad,
      active: ad.active !== 0,
      impressions_30d: m.impressions,
      clicks_30d: m.clicks,
    };
  });

  return jsonResponse({
    admin_pubkey: gate.pubkey,
    active_subscribers: activeSubscribers,
    total_impressions_30d: totalImpressions,
    total_clicks_30d: totalClicks,
    settings,
    ads: enrichedAds,
  });
}

async function handleAdminUpsertAd(request, env) {
  const gate = await requireAdmin(request, env);
  if (!gate.ok) return gate.response;

  const body = await request.json().catch(() => null);
  const validated = validateAdminAdPayload(body);
  if (!validated.ok) {
    return jsonResponse({ error: validated.reason }, 400);
  }

  const ad = validated.ad;
  const nowIso = new Date().toISOString();
  if (env.DB) {
    await env.DB.prepare(
      `INSERT INTO native_ads (id, placement, title, subtitle, cta_label, target_url, image_url, sponsor_name, badge_text, work_tag, priority, active, created_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
       ON CONFLICT(id) DO UPDATE SET
         placement = excluded.placement,
         title = excluded.title,
         subtitle = excluded.subtitle,
         cta_label = excluded.cta_label,
         target_url = excluded.target_url,
         image_url = excluded.image_url,
         sponsor_name = excluded.sponsor_name,
         badge_text = excluded.badge_text,
         work_tag = excluded.work_tag,
         priority = excluded.priority,
         active = excluded.active`,
    )
      .bind(
        ad.id,
        ad.placement,
        ad.title,
        ad.subtitle,
        ad.cta_label,
        ad.target_url,
        ad.image_url,
        ad.sponsor_name,
        ad.badge_text,
        ad.work_tag,
        ad.priority,
        ad.active,
        nowIso,
      )
      .run();
  }

  return jsonResponse({ ok: true, ad: { ...ad, active: ad.active === 1 } });
}

async function handleAdminDeleteAd(request, env) {
  const gate = await requireAdmin(request, env);
  if (!gate.ok) return gate.response;

  const url = new URL(request.url);
  const adId = (url.searchParams.get('id') || '').trim();
  if (!adId) return jsonResponse({ error: 'missing_ad_id' }, 400);

  if (env.DB) {
    await env.DB.prepare('DELETE FROM native_ads WHERE id = ?1')
      .bind(adId)
      .run();
  }
  return jsonResponse({ ok: true, deleted_id: adId });
}

async function handleAdminSettings(request, env) {
  const gate = await requireAdmin(request, env);
  if (!gate.ok) return gate.response;

  const body = await request.json().catch(() => null);
  if (!body || typeof body !== 'object') {
    return jsonResponse({ error: 'invalid_json' }, 400);
  }

  const nowIso = new Date().toISOString();
  const statements = [];

  if (body.affiliate_amazon_tag !== undefined) {
    const tag = String(body.affiliate_amazon_tag || '').trim().slice(0, 64);
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('affiliate_amazon_tag', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(tag, nowIso),
      );
    }
  }

  if (body.ad_frequency_posts !== undefined) {
    const freq = Math.max(3, Math.min(30, Math.round(Number(body.ad_frequency_posts) || 6)));
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('ad_frequency_posts', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(String(freq), nowIso),
      );
    }
  }

  if (body.sdk_ad_provider !== undefined) {
    const provider = normalizeSdkProvider(body.sdk_ad_provider);
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('sdk_ad_provider', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(provider, nowIso),
      );
    }
  }

  if (body.sdk_test_mode !== undefined) {
    const enabled = body.sdk_test_mode === true || String(body.sdk_test_mode).toLowerCase() === 'true';
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('sdk_test_mode', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(enabled ? 'true' : 'false', nowIso),
      );
    }
  }

  if (body.sdk_interstitial_cooldown_min !== undefined) {
    const min = Math.max(1, Math.min(120, Math.round(Number(body.sdk_interstitial_cooldown_min) || 10)));
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('sdk_interstitial_cooldown_min', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(String(min), nowIso),
      );
    }
  }

  if (body.sdk_chapters_per_interstitial !== undefined) {
    const chaps = Math.max(1, Math.min(20, Math.round(Number(body.sdk_chapters_per_interstitial) || 3)));
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('sdk_chapters_per_interstitial', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(String(chaps), nowIso),
      );
    }
  }

  if (body.sdk_rewarded_ad_free_minutes !== undefined) {
    const mins = Math.max(15, Math.min(1440, Math.round(Number(body.sdk_rewarded_ad_free_minutes) || 120)));
    if (env.DB) {
      statements.push(
        env.DB.prepare(
          `INSERT INTO gateway_settings (key, value, updated_at)
           VALUES ('sdk_rewarded_ad_free_minutes', ?1, ?2)
           ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at`,
        ).bind(String(mins), nowIso),
      );
    }
  }

  if (env.DB && statements.length > 0) {
    await env.DB.batch(statements);
  }

  const updated = await loadGatewaySettings(env);
  return jsonResponse({ ok: true, settings: updated });
}

async function handleCheckout(request, env) {
  const auth = await verifyNip98Request(request);
  if (auth.status === 'invalid') {
    return jsonResponse(
      { error: 'invalid_nip98_auth', reason: auth.reason },
      401,
    );
  }
  const body = await request.json().catch(() => ({}));
  const tier = String(body.tier || 'plus').toLowerCase();
  const pubkey = (
    auth.status === 'valid' ? auth.pubkey : String(body.pubkey || '')
  ).toLowerCase();

  if (!HEX64_RE.test(pubkey)) {
    return jsonResponse({ error: 'invalid_pubkey' }, 400);
  }
  if (tier !== 'plus' && tier !== 'pro') {
    return jsonResponse({ error: 'invalid_tier' }, 400);
  }

  // 1) Provedor principal: Mercado Pago Checkout Pro (Pix + Cartão BR)
  if (env.MP_ACCESS_TOKEN) {
    try {
      const origin = new URL(request.url).origin;
      const pref = await createMercadoPagoPreference({
        pubkeyHex: pubkey,
        tier,
        env,
        workerOrigin: origin,
      });
      return jsonResponse({
        checkout_url: pref.checkoutUrl,
        preference_id: pref.preferenceId,
        provider: pref.provider,
        tier: pref.tier,
        price_brl: pref.unitPriceBrl,
      });
    } catch (err) {
      return jsonResponse(
        { error: 'mercadopago_checkout_failed', detail: String(err?.message || err) },
        502,
      );
    }
  }

  // 2) Fallback: link estático configurado manualmente (CHECKOUT_PLUS_URL / CHECKOUT_PRO_URL)
  const baseUrl = tier === 'pro' ? env.CHECKOUT_PRO_URL : env.CHECKOUT_PLUS_URL;
  if (!baseUrl) {
    return jsonResponse({ error: 'checkout_not_configured' }, 503);
  }

  const checkoutUrl = new URL(baseUrl);
  checkoutUrl.searchParams.set('external_reference', `${pubkey}:${tier}:30`);
  return jsonResponse({ checkout_url: checkoutUrl.toString(), provider: 'static_link' });
}

async function grantEntitlementInDb(env, {
  pubkey,
  tier,
  durationDays,
  eventId,
  provider,
  amountCents,
  currency = 'BRL',
}) {
  const nowIso = new Date().toISOString();
  let existingExpiresAt = null;

  if (env.DB) {
    const existingEvent = await env.DB.prepare(
      'SELECT event_id FROM payment_events WHERE event_id = ?1 LIMIT 1',
    )
      .bind(eventId)
      .first();
    if (existingEvent) {
      return { duplicate: true, expiresAt: null, adsEnabled: tier === 'free' };
    }

    const existingRow = await env.DB.prepare(
      'SELECT expires_at FROM entitlements WHERE pubkey_hex = ?1 LIMIT 1',
    )
      .bind(pubkey)
      .first();
    existingExpiresAt = existingRow?.expires_at || null;
  }

  const expiresAt =
    tier === 'free'
      ? null
      : computeNewExpirationIso(existingExpiresAt, durationDays);
  const adsEnabled = tier === 'free' ? 1 : 0;

  if (env.DB) {
    await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO entitlements (pubkey_hex, tier, ads_enabled, expires_at, source, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)
         ON CONFLICT(pubkey_hex) DO UPDATE SET
           tier = excluded.tier,
           ads_enabled = excluded.ads_enabled,
           expires_at = excluded.expires_at,
           source = excluded.source,
           updated_at = excluded.updated_at`,
      ).bind(pubkey, tier, adsEnabled, expiresAt, provider, nowIso),
      env.DB.prepare(
        `INSERT OR IGNORE INTO payment_events (event_id, pubkey_hex, provider, tier, amount_cents, currency, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)`,
      ).bind(eventId, pubkey, provider, tier, amountCents, currency, nowIso),
    ]);
  }

  return { duplicate: false, expiresAt, adsEnabled: adsEnabled === 1 };
}

async function handleMercadoPagoWebhook(request, env) {
  if (!env.MP_ACCESS_TOKEN) {
    return jsonResponse({ error: 'mercadopago_not_configured' }, 503);
  }

  const url = new URL(request.url);
  const body = await request.json().catch(() => ({}));

  const topic = String(
    body?.type || body?.topic || url.searchParams.get('type') || url.searchParams.get('topic') || '',
  ).toLowerCase();
  const dataId =
    url.searchParams.get('data.id') ||
    url.searchParams.get('id') ||
    body?.data?.id ||
    null;

  // Valida assinatura oficial x-signature quando MP_WEBHOOK_SECRET estiver configurado.
  const sigCheck = await verifyMercadoPagoSignature({
    xSignature: request.headers.get('x-signature'),
    xRequestId: request.headers.get('x-request-id'),
    dataId,
    secret: env.MP_WEBHOOK_SECRET || '',
  });
  if (!sigCheck.ok) {
    return jsonResponse({ error: 'invalid_mp_signature', reason: sigCheck.reason }, 401);
  }

  // Ignora notificações que não sejam de pagamento (ex.: merchant_order) sem retornar erro.
  if (topic && topic !== 'payment') {
    return jsonResponse({ ok: true, ignored: true, reason: `topic_${topic}` });
  }
  if (!dataId) {
    return jsonResponse({ ok: true, ignored: true, reason: 'missing_payment_id' });
  }

  let payment;
  try {
    payment = await fetchMercadoPagoPayment({ paymentId: dataId, env });
  } catch (err) {
    return jsonResponse(
      { error: 'mp_payment_lookup_failed', detail: String(err?.message || err) },
      502,
    );
  }

  if (String(payment?.status || '').toLowerCase() !== 'approved') {
    return jsonResponse({
      ok: true,
      ignored: true,
      payment_id: String(dataId),
      payment_status: payment?.status || 'unknown',
    });
  }

  const parsedRef = parseExternalReference(payment?.external_reference);
  if (!parsedRef) {
    return jsonResponse(
      { error: 'invalid_external_reference', payment_id: String(dataId) },
      400,
    );
  }

  const amountCents = Math.round(Number(payment?.transaction_amount || 0) * 100);
  const currency = String(payment?.currency_id || 'BRL').toUpperCase();
  const result = await grantEntitlementInDb(env, {
    pubkey: parsedRef.pubkey,
    tier: parsedRef.tier,
    durationDays: parsedRef.durationDays,
    eventId: `mp:${payment.id || dataId}`,
    provider: 'mercadopago',
    amountCents,
    currency,
  });

  return jsonResponse({
    ok: true,
    duplicate: result.duplicate,
    pubkey_hex: parsedRef.pubkey,
    tier: parsedRef.tier,
    ads_enabled: result.adsEnabled,
    expires_at: result.expiresAt,
    payment_id: String(payment.id || dataId),
  });
}

async function handlePaymentWebhook(request, env) {
  const expectedSecret = env.PAYMENT_WEBHOOK_SECRET || '';
  const providedSecret = request.headers.get('X-Webhook-Secret') || '';
  if (!expectedSecret || !timingSafeEqual(providedSecret, expectedSecret)) {
    return jsonResponse({ error: 'unauthorized' }, 401);
  }

  const body = await request.json().catch(() => null);
  if (!body) return jsonResponse({ error: 'invalid_json' }, 400);

  const pubkey = String(body.pubkey_hex || '').toLowerCase();
  const tier = ['free', 'plus', 'pro'].includes(String(body.tier))
    ? String(body.tier)
    : 'plus';
  const durationDays = Math.max(1, Math.min(3650, Number(body.duration_days || 30)));
  const eventId = String(body.event_id || crypto.randomUUID());
  const provider = String(body.provider || 'pix');
  const amountCents = Number(body.amount_cents || 0);

  if (!HEX64_RE.test(pubkey)) {
    return jsonResponse({ error: 'invalid_pubkey' }, 400);
  }

  const result = await grantEntitlementInDb(env, {
    pubkey,
    tier,
    durationDays,
    eventId,
    provider,
    amountCents,
    currency: String(body.currency || 'BRL').toUpperCase(),
  });

  return jsonResponse({
    ok: true,
    duplicate: result.duplicate,
    pubkey_hex: pubkey,
    tier,
    ads_enabled: result.adsEnabled,
    expires_at: result.expiresAt,
  });
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return jsonResponse({ ok: true });
    }

    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/health') {
      return jsonResponse({
        status: 'ok',
        service: 'daostream-gateway',
        active_kid: env.ACTIVE_CATALOG_KID || null,
      });
    }

    if (request.method === 'GET' && url.pathname === '/v1/session') {
      return handleSession(request, env);
    }

    if (request.method === 'GET' && url.pathname === '/v1/ads') {
      return handleAds(request, env);
    }

    if (request.method === 'POST' && url.pathname === '/v1/ads/track') {
      return handleTrackAd(request, env);
    }

    if (request.method === 'GET' && url.pathname === '/v1/admin/overview') {
      return handleAdminOverview(request, env);
    }

    if (request.method === 'POST' && url.pathname === '/v1/admin/ads') {
      return handleAdminUpsertAd(request, env);
    }

    if (request.method === 'DELETE' && url.pathname === '/v1/admin/ads') {
      return handleAdminDeleteAd(request, env);
    }

    if (request.method === 'POST' && url.pathname === '/v1/admin/settings') {
      return handleAdminSettings(request, env);
    }

    if (request.method === 'POST' && url.pathname === '/v1/checkout') {
      return handleCheckout(request, env);
    }

    if (request.method === 'POST' && url.pathname === '/v1/webhooks/mercadopago') {
      return handleMercadoPagoWebhook(request, env);
    }

    if (request.method === 'POST' && url.pathname === '/v1/webhooks/payment') {
      return handlePaymentWebhook(request, env);
    }

    return jsonResponse({ error: 'not_found' }, 404);
  },
};

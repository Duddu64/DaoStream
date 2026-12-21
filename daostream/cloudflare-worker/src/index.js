/**
 * DaoStream Gateway — Cloudflare Worker + D1 (Plano Gratuito: 100k req/dia, sem cartão).
 *
 * Responsabilidades unificadas:
 * 1. GET  /health               -> Health-check sem vazar segredos.
 * 2. GET  /v1/session           -> Valida NIP-98 (kind 27235), consulta plano no D1 e
 *                                  entrega chaves rotacionadas do catálogo cifrado (AES-256-GCM).
 * 3. GET  /v1/ads               -> Entrega cards nativos/afiliados não-intrusivos (IAdProvider).
 * 4. POST /v1/checkout              -> Cria preferência Checkout Pro (Mercado Pago) ou usa link estático.
 * 5. POST /v1/webhooks/mercadopago  -> Webhook oficial Mercado Pago (HMAC-SHA256 + verificação /v1/payments/{id}).
 * 6. POST /v1/webhooks/payment      -> Webhook genérico/manual protegido por X-Webhook-Secret.
 */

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
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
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
  let allKeys = {};
  try {
    allKeys = JSON.parse(env.CATALOG_KEYS_JSON || '{}');
  } catch {
    allKeys = {};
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
  const adFreq = Number(env.AD_FREQUENCY_POSTS || 6);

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
    tier,
    ads_enabled: adsEnabled,
    ad_frequency_posts: Number.isFinite(adFreq) ? adFreq : 6,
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

  let ads = [];
  if (env.DB) {
    const { results } = await env.DB.prepare(
      `SELECT id, placement, title, subtitle, cta_label, target_url, image_url, sponsor_name, badge_text
       FROM native_ads
       WHERE placement = ?1 AND active = 1 AND (work_tag IS NULL OR work_tag = '' OR lower(work_tag) = ?2)
       ORDER BY priority DESC, created_at DESC
       LIMIT 10`,
    )
      .bind(placement, workTag)
      .all();
    ads = results || [];
  }

  return jsonResponse({ ads });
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

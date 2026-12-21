/**
 * Integração oficial Mercado Pago (Checkout Pro + Webhook HMAC-SHA256)
 * para Cloudflare Workers — zero dependências externas (WebCrypto nativo).
 *
 * Fluxo seguro:
 * 1. `createMercadoPagoPreference` cria uma preferência Checkout Pro (Pix + Cartão)
 *    vinculando `external_reference = "<pubkey_hex>:<tier>:<duration_days>"`.
 * 2. Quando o usuário paga, o Mercado Pago chama `POST /v1/webhooks/mercadopago`.
 * 3. `verifyMercadoPagoSignature` valida o header `x-signature` (HMAC-SHA256) se
 *    `MP_WEBHOOK_SECRET` estiver configurado.
 * 4. `fetchMercadoPagoPayment` consulta diretamente `GET /v1/payments/{id}` usando
 *    `MP_ACCESS_TOKEN` e só ativa o plano quando `status === "approved"`.
 */

const HEX64_RE = /^[0-9a-f]{64}$/;
const VALID_TIERS = new Set(['plus', 'pro']);

function bytesToHex(bytes) {
  let out = '';
  for (const b of bytes) out += b.toString(16).padStart(2, '0');
  return out;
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

/**
 * Monta e analisa `external_reference` no formato `<pubkey_hex>:<tier>[:<days>]`.
 */
export function buildExternalReference(pubkeyHex, tier, durationDays = 30) {
  const pk = String(pubkeyHex || '').trim().toLowerCase();
  const normalizedTier = String(tier || 'plus').trim().toLowerCase();
  const days = Math.max(1, Math.min(3650, Math.round(Number(durationDays) || 30)));
  if (!HEX64_RE.test(pk)) {
    throw new Error('invalid_pubkey');
  }
  if (!VALID_TIERS.has(normalizedTier)) {
    throw new Error('invalid_tier');
  }
  return `${pk}:${normalizedTier}:${days}`;
}

export function parseExternalReference(raw) {
  const parts = String(raw || '').trim().split(':');
  if (parts.length < 2) return null;
  const pubkey = parts[0].trim().toLowerCase();
  const tier = parts[1].trim().toLowerCase();
  const daysRaw = parts.length >= 3 ? Number(parts[2]) : 30;
  const durationDays =
    Number.isFinite(daysRaw) && daysRaw >= 1 && daysRaw <= 3650
      ? Math.round(daysRaw)
      : 30;

  if (!HEX64_RE.test(pubkey) || !VALID_TIERS.has(tier)) return null;
  return { pubkey, tier, durationDays };
}

/**
 * Calcula nova data de expiração preservando dias restantes em caso de renovação antecipada.
 */
export function computeNewExpirationIso(existingExpiresAtIso, durationDays, nowMs = Date.now()) {
  const existingMs = existingExpiresAtIso ? Date.parse(existingExpiresAtIso) : NaN;
  const baseMs = Number.isFinite(existingMs) && existingMs > nowMs ? existingMs : nowMs;
  return new Date(baseMs + durationDays * 86400 * 1000).toISOString();
}

/**
 * Resolve preço em BRL configurado em `env` (default: Plus R$ 9,90 / Pro R$ 19,90).
 */
export function resolvePlanSpec(tier, env = {}) {
  const normalized = String(tier || 'plus').trim().toLowerCase();
  if (normalized === 'pro') {
    const price = Number(env.MP_PRO_PRICE_BRL || 19.9);
    return {
      tier: 'pro',
      id: 'daostream-pro-30d',
      title: 'DaoStream Pro (30 dias — Sem anúncios)',
      description: 'Zero anúncios, Theme Factory completo, selo Pro e apoio à infraestrutura.',
      unitPrice: Number.isFinite(price) && price > 0 ? price : 19.9,
      durationDays: 30,
    };
  }
  const price = Number(env.MP_PLUS_PRICE_BRL || 9.9);
  return {
    tier: 'plus',
    id: 'daostream-plus-30d',
    title: 'DaoStream Plus (30 dias — Sem anúncios)',
    description: 'Zero anúncios no Feed e no Leitor, wallpaper customizado e selo Plus.',
    unitPrice: Number.isFinite(price) && price > 0 ? price : 9.9,
    durationDays: 30,
  };
}

/**
 * Valida assinatura HMAC-SHA256 oficial do Mercado Pago (`x-signature: ts=...,v1=...`).
 *
 * Manifest oficial MP: `id:<data.id>;request-id:<x-request-id>;ts:<ts>;`
 * (omitindo chaves ausentes e normalizando `data.id` alfanumérico em minúsculas).
 */
export async function verifyMercadoPagoSignature({
  xSignature,
  xRequestId,
  dataId,
  secret,
}) {
  if (!secret) return { ok: true, skipped: true };
  if (!xSignature) return { ok: false, reason: 'missing_x_signature' };

  const entries = {};
  for (const part of String(xSignature).split(',')) {
    const eq = part.indexOf('=');
    if (eq <= 0) continue;
    const k = part.slice(0, eq).trim().toLowerCase();
    const v = part.slice(eq + 1).trim();
    if (k && v) entries[k] = v;
  }

  const ts = entries.ts;
  const v1 = entries.v1;
  if (!ts || !v1) {
    return { ok: false, reason: 'malformed_x_signature' };
  }

  let manifest = '';
  if (dataId != null && String(dataId).trim() !== '') {
    manifest += `id:${String(dataId).trim().toLowerCase()};`;
  }
  if (xRequestId != null && String(xRequestId).trim() !== '') {
    manifest += `request-id:${String(xRequestId).trim()};`;
  }
  manifest += `ts:${ts};`;

  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    'raw',
    enc.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sigBuf = await crypto.subtle.sign('HMAC', key, enc.encode(manifest));
  const expectedHex = bytesToHex(new Uint8Array(sigBuf));

  if (!timingSafeEqual(expectedHex, v1.toLowerCase())) {
    return { ok: false, reason: 'signature_mismatch' };
  }
  return { ok: true, skipped: false, ts };
}

/**
 * Cria uma Preferência Checkout Pro (Pix + Cartão) na API oficial do Mercado Pago.
 */
export async function createMercadoPagoPreference({
  pubkeyHex,
  tier,
  env,
  workerOrigin,
  fetchImpl = fetch,
}) {
  const accessToken = String(env.MP_ACCESS_TOKEN || '').trim();
  if (!accessToken) {
    throw new Error('mp_access_token_missing');
  }

  const spec = resolvePlanSpec(tier, env);
  const externalReference = buildExternalReference(
    pubkeyHex,
    spec.tier,
    spec.durationDays,
  );

  const payload = {
    items: [
      {
        id: spec.id,
        title: spec.title,
        description: spec.description,
        quantity: 1,
        currency_id: 'BRL',
        unit_price: spec.unitPrice,
      },
    ],
    external_reference: externalReference,
    statement_descriptor: 'DAOSTREAM',
    metadata: {
      pubkey_hex: pubkeyHex.toLowerCase(),
      tier: spec.tier,
      duration_days: spec.durationDays,
    },
    notification_url: `${workerOrigin}/v1/webhooks/mercadopago`,
  };

  if (env.MP_SUCCESS_URL) {
    payload.back_urls = {
      success: env.MP_SUCCESS_URL,
      pending: env.MP_PENDING_URL || env.MP_SUCCESS_URL,
      failure: env.MP_FAILURE_URL || env.MP_SUCCESS_URL,
    };
    payload.auto_return = 'approved';
  }

  const resp = await fetchImpl('https://api.mercadopago.com/checkout/preferences', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
      'X-Idempotency-Key': `${externalReference}:${Math.floor(Date.now() / 60000)}`,
    },
    body: JSON.stringify(payload),
  });

  if (!resp.ok) {
    const errText = await resp.text().catch(() => '');
    throw new Error(`mp_preference_http_${resp.status}:${errText.slice(0, 200)}`);
  }

  const data = await resp.json();
  const useSandbox = String(env.MP_USE_SANDBOX || '').toLowerCase() === 'true';
  const checkoutUrl = useSandbox
    ? data.sandbox_init_point || data.init_point
    : data.init_point || data.sandbox_init_point;

  if (!checkoutUrl) {
    throw new Error('mp_preference_missing_init_point');
  }

  return {
    checkoutUrl,
    preferenceId: data.id || null,
    externalReference,
    tier: spec.tier,
    unitPriceBrl: spec.unitPrice,
    provider: 'mercadopago',
  };
}

/**
 * Consulta a API oficial `/v1/payments/{id}` para confirmar status real do pagamento.
 */
export async function fetchMercadoPagoPayment({
  paymentId,
  env,
  fetchImpl = fetch,
}) {
  const accessToken = String(env.MP_ACCESS_TOKEN || '').trim();
  if (!accessToken) {
    throw new Error('mp_access_token_missing');
  }

  const cleanId = encodeURIComponent(String(paymentId || '').trim());
  const resp = await fetchImpl(`https://api.mercadopago.com/v1/payments/${cleanId}`, {
    method: 'GET',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      Accept: 'application/json',
    },
  });

  if (!resp.ok) {
    throw new Error(`mp_payment_lookup_http_${resp.status}`);
  }
  return resp.json();
}

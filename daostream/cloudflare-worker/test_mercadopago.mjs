import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import {
  buildExternalReference,
  computeNewExpirationIso,
  createMercadoPagoPreference,
  parseExternalReference,
  resolvePlanSpec,
  verifyMercadoPagoSignature,
} from './src/mercadopago.js';

const samplePubkey = 'a'.repeat(64);

// 1) external_reference round-trip & validation
const ref = buildExternalReference(samplePubkey, 'plus', 30);
assert.equal(ref, `${samplePubkey}:plus:30`);
assert.deepEqual(parseExternalReference(ref), {
  pubkey: samplePubkey,
  tier: 'plus',
  durationDays: 30,
});
assert.equal(parseExternalReference('invalid:plus'), null);
assert.equal(parseExternalReference(`${samplePubkey}:invalid`), null);

// 2) Plan pricing defaults & overrides
assert.equal(resolvePlanSpec('plus').unitPrice, 9.9);
assert.equal(resolvePlanSpec('pro').unitPrice, 19.9);
assert.equal(resolvePlanSpec('plus', { MP_PLUS_PRICE_BRL: '12.50' }).unitPrice, 12.5);

// 3) Early renewal extends existing expiration instead of discarding remaining days
const nowMs = Date.parse('2026-12-21T12:00:00.000Z');
const activeExpiry = '2027-01-01T12:00:00.000Z';
const extended = computeNewExpirationIso(activeExpiry, 30, nowMs);
assert.equal(extended, '2027-01-31T12:00:00.000Z');

const expiredOld = '2026-11-01T12:00:00.000Z';
const fresh = computeNewExpirationIso(expiredOld, 30, nowMs);
assert.equal(fresh, '2027-01-20T12:00:00.000Z');

// 4) Mercado Pago official HMAC-SHA256 x-signature validation
const secret = 'mp-webhook-secret-test';
const dataId = '1234567890';
const requestId = 'req-abc-123';
const ts = '1797864000';
const manifest = `id:${dataId};request-id:${requestId};ts:${ts};`;
const v1 = crypto.createHmac('sha256', secret).update(manifest).digest('hex');

const validSig = await verifyMercadoPagoSignature({
  xSignature: `ts=${ts},v1=${v1}`,
  xRequestId: requestId,
  dataId,
  secret,
});
assert.equal(validSig.ok, true);
assert.equal(validSig.skipped, false);

const tamperedSig = await verifyMercadoPagoSignature({
  xSignature: `ts=${ts},v1=${'0'.repeat(64)}`,
  xRequestId: requestId,
  dataId,
  secret,
});
assert.equal(tamperedSig.ok, false);
assert.equal(tamperedSig.reason, 'signature_mismatch');

const missingSig = await verifyMercadoPagoSignature({
  xSignature: '',
  xRequestId: requestId,
  dataId,
  secret,
});
assert.equal(missingSig.ok, false);
assert.equal(missingSig.reason, 'missing_x_signature');

// 5) Checkout Pro preference builder (mocked fetch)
let capturedBody = null;
const pref = await createMercadoPagoPreference({
  pubkeyHex: samplePubkey,
  tier: 'plus',
  env: { MP_ACCESS_TOKEN: 'APP_USR-test-token' },
  workerOrigin: 'https://daostream-gateway.dao-do-stream.workers.dev',
  fetchImpl: async (url, init) => {
    assert.equal(url, 'https://api.mercadopago.com/checkout/preferences');
    assert.equal(init.headers.Authorization, 'Bearer APP_USR-test-token');
    capturedBody = JSON.parse(init.body);
    return new Response(
      JSON.stringify({
        id: 'pref_123',
        init_point: 'https://www.mercadopago.com.br/checkout/v1/redirect?pref_id=pref_123',
      }),
      { status: 201, headers: { 'Content-Type': 'application/json' } },
    );
  },
});

assert.equal(pref.provider, 'mercadopago');
assert.equal(pref.preferenceId, 'pref_123');
assert.equal(capturedBody.external_reference, `${samplePubkey}:plus:30`);
assert.equal(
  capturedBody.notification_url,
  'https://daostream-gateway.dao-do-stream.workers.dev/v1/webhooks/mercadopago',
);
assert.equal(capturedBody.items[0].unit_price, 9.9);

console.log('ALL MERCADO PAGO WORKER TESTS PASSED!');

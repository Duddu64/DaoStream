import assert from 'node:assert/strict';
import {
  buildContextualAmazonAd,
  buildHouseAds,
  decodeNpubToHex,
  isAdminPubkey,
  recordAdMetric,
  validateAdminAdPayload,
} from './src/ads.js';
import worker from './src/index.js';

const adminPk = 'a'.repeat(64);
const userPk = 'b'.repeat(64);

// 1) Contextual Amazon Associados ad generation
const ctxAd = buildContextualAmazonAd({
  workTitle: 'Solo Leveling',
  workSlug: 'solo-leveling',
  placement: 'reader_chapter_end',
  amazonTag: 'daostream-20',
});
assert.ok(ctxAd);
assert.equal(ctxAd.id, 'aff-amz-solo-leveling');
assert.equal(ctxAd.badge_text, 'Afiliado');
assert.equal(
  ctxAd.target_url,
  'https://www.amazon.com.br/s?k=Solo%20Leveling%20manga&tag=daostream-20',
);
assert.equal(
  buildContextualAmazonAd({
    workTitle: 'Solo Leveling',
    workSlug: 'solo-leveling',
    placement: 'reader_chapter_end',
    amazonTag: '',
  }),
  null,
);

// 2) House Ads fallback
const house = buildHouseAds('feed_inline');
assert.equal(house.length, 2);
assert.equal(house[0].internal_action, 'open_plans');
assert.equal(house[1].internal_action, 'open_support_creators');

// 3) Admin pubkey allowlist (supports both 64-char hex and Bech32 npub1...)
assert.equal(isAdminPubkey(adminPk, { ADMIN_PUBKEYS: `${adminPk}, ${userPk}` }), true);
assert.equal(isAdminPubkey('c'.repeat(64), { ADMIN_PUBKEYS: adminPk }), false);
assert.equal(isAdminPubkey(adminPk, {}), false);
const botNpub = 'npub1dsqkhay08ec2vvwn3xrt7mhxm0wx55v7pr8vhppkq3tyjm9a3wws28ujt9';
const botHex = '6c016bf48f3e70a631d38986bf6ee6dbdc6a519e08cecb84360456496cbd8b9d';
assert.equal(decodeNpubToHex(botNpub), botHex);
assert.equal(isAdminPubkey(botHex, { ADMIN_PUBKEYS: botNpub }), true);

// 4) Admin campaign payload validation (strict HTTPS)
const badHttp = validateAdminAdPayload({
  id: 'promo-1',
  placement: 'feed_inline',
  title: 'Promo',
  target_url: 'http://insecure.example',
});
assert.equal(badHttp.ok, false);
assert.equal(badHttp.reason, 'invalid_target_url_https_required');

const goodAd = validateAdminAdPayload({
  id: 'amz-solo-1',
  placement: 'reader_chapter_end',
  title: 'Solo Leveling Vol. 1',
  subtitle: 'Edição física oficial',
  cta_label: 'Comprar',
  target_url: 'https://www.amazon.com.br/dp/B000000',
  work_tag: 'Solo-Leveling',
  priority: 25,
  active: true,
});
assert.equal(goodAd.ok, true);
assert.equal(goodAd.ad.work_tag, 'solo-leveling');
assert.equal(goodAd.ad.active, 1);

// 5) Privacy-first ad metrics tracking validation
const badMetric = await recordAdMetric({}, {
  adId: 'ad1',
  placement: 'invalid',
  eventType: 'click',
});
assert.equal(badMetric.ok, false);

const okMetric = await recordAdMetric({}, {
  adId: 'aff-amz-solo',
  placement: 'reader_chapter_end',
  eventType: 'impression',
  dateIso: '2026-12-21T20:00:00.000Z',
});
assert.equal(okMetric.ok, true);
assert.equal(okMetric.metric_date, '2026-12-21');

// 6) Worker /v1/ads fallback returns contextual Amazon ad when title & tag present
const adsResp = await worker.fetch(
  new Request('https://gateway.example/v1/ads?placement=reader_chapter_end&work=one-piece&title=One%20Piece'),
  { AFFILIATE_AMAZON_TAG: 'daostream-20' },
);
assert.equal(adsResp.status, 200);
const adsJson = await adsResp.json();
assert.equal(adsJson.ads.length, 1);
assert.equal(adsJson.ads[0].id, 'aff-amz-one-piece');

// 7) Worker /v1/admin/overview rejects unauthenticated request with 401
const adminDeny = await worker.fetch(
  new Request('https://gateway.example/v1/admin/overview'),
  { ADMIN_PUBKEYS: adminPk },
);
assert.equal(adminDeny.status, 401);

// 8) Worker /v1/session recovers raw Base64 or single-quoted CATALOG_KEYS_JSON automatically
const rawB64 = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
const rawKeyResp = await worker.fetch(
  new Request('https://gateway.example/v1/session'),
  { ACTIVE_CATALOG_KID: '2026-12', CATALOG_KEYS_JSON: rawB64 },
);
const rawKeyJson = await rawKeyResp.json();
assert.equal(rawKeyJson.catalog_keys['2026-12'], rawB64);

const singleQuoteResp = await worker.fetch(
  new Request('https://gateway.example/v1/session'),
  { ACTIVE_CATALOG_KID: '2026-12', CATALOG_KEYS_JSON: `{'2026-12':'${rawB64}'}` },
);
const singleQuoteJson = await singleQuoteResp.json();
assert.equal(singleQuoteJson.catalog_keys['2026-12'], rawB64);

// 9) Worker /v1/session returns sdk_ads kill-switch, test_mode & cooldown configuration
const sdkResp = await worker.fetch(
  new Request('https://gateway.example/v1/session'),
  {
    SDK_AD_PROVIDER: 'startio',
    SDK_TEST_MODE: 'true',
    SDK_INTERSTITIAL_COOLDOWN_MIN: '12',
    SDK_CHAPTERS_PER_INTERSTITIAL: '4',
    SDK_REWARDED_AD_FREE_MINUTES: '180',
  },
);
const sdkJson = await sdkResp.json();
assert.deepEqual(sdkJson.sdk_ads, {
  provider: 'startio',
  test_mode: true,
  interstitial_cooldown_min: 12,
  chapters_per_interstitial: 4,
  rewarded_ad_free_minutes: 180,
});

console.log('ALL ADS, CONTEXTUAL AFFILIATE & ADMIN WORKER TESTS PASSED!');

/**
 * Verificação criptográfica completa de eventos NOSTR (NIP-01 SHA-256 id +
 * assinatura Schnorr BIP-340 em secp256k1) e cabeçalho HTTP NIP-98 (kind 27235).
 *
 * Implementação 100% pura em JavaScript (BigInt + WebCrypto `crypto.subtle`),
 * sem dependências externas e compatível nativamente com Cloudflare Workers.
 */

const P = 0xfffffffffffffffffffffffffffffffffffffffffffffffffffffffefffffc2fn;
const N = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n;
const Gx = 0x79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798n;
const Gy = 0x483ada7726a3c4655da4fbfc0e1108a8fd17b448a68554199c47d08ffb10d4b8n;
const SQRT_EXP = (P + 1n) >> 2n;

const HEX64_RE = /^[0-9a-f]{64}$/;
const HEX128_RE = /^[0-9a-f]{128}$/;

const textEncoder = new TextEncoder();

function mod(a, m = P) {
  const r = a % m;
  return r >= 0n ? r : r + m;
}

function powMod(base, exp, m = P) {
  let result = 1n;
  let b = mod(base, m);
  let e = exp;
  while (e > 0n) {
    if (e & 1n) result = mod(result * b, m);
    b = mod(b * b, m);
    e >>= 1n;
  }
  return result;
}

function modInv(a, m = P) {
  return powMod(a, m - 2n, m);
}

/**
 * Aritmética em coordenadas Jacobianas (X, Y, Z) sobre secp256k1 (a = 0, b = 7).
 * Ponto no infinito representado por Z === 0n.
 */
function pointDouble(pt) {
  const [x1, y1, z1] = pt;
  if (z1 === 0n || y1 === 0n) return [0n, 1n, 0n];
  const xx = mod(x1 * x1);
  const yy = mod(y1 * y1);
  const yyyy = mod(yy * yy);
  const s = mod(4n * x1 * yy);
  const m = mod(3n * xx);
  const x3 = mod(m * m - 2n * s);
  const y3 = mod(m * (s - x3) - 8n * yyyy);
  const z3 = mod(2n * y1 * z1);
  return [x3, y3, z3];
}

function pointAdd(p1, p2) {
  const [x1, y1, z1] = p1;
  const [x2, y2, z2] = p2;
  if (z1 === 0n) return p2;
  if (z2 === 0n) return p1;

  const z1z1 = mod(z1 * z1);
  const z2z2 = mod(z2 * z2);
  const u1 = mod(x1 * z2z2);
  const u2 = mod(x2 * z1z1);
  const s1 = mod(y1 * z2 * z2z2);
  const s2 = mod(y2 * z1 * z1z1);

  if (u1 === u2) {
    if (s1 !== s2) return [0n, 1n, 0n];
    return pointDouble(p1);
  }

  const h = mod(u2 - u1);
  const r = mod(s2 - s1);
  const hh = mod(h * h);
  const hhh = mod(h * hh);
  const v = mod(u1 * hh);
  const x3 = mod(r * r - hhh - 2n * v);
  const y3 = mod(r * (v - x3) - s1 * hhh);
  const z3 = mod(h * z1 * z2);
  return [x3, y3, z3];
}

function pointMul(pt, scalar) {
  let k = mod(scalar, N);
  let res = [0n, 1n, 0n];
  let addend = pt;
  while (k > 0n) {
    if (k & 1n) res = pointAdd(res, addend);
    addend = pointDouble(addend);
    k >>= 1n;
  }
  return res;
}

function toAffine(pt) {
  const [x, y, z] = pt;
  if (z === 0n) return null;
  const zInv = modInv(z, P);
  const zInv2 = mod(zInv * zInv);
  const zInv3 = mod(zInv2 * zInv);
  return [mod(x * zInv2), mod(y * zInv3)];
}

function liftX(x) {
  if (x >= P) return null;
  const c = mod(powMod(x, 3n, P) + 7n, P);
  const y = powMod(c, SQRT_EXP, P);
  if (mod(y * y, P) !== c) return null;
  const evenY = (y & 1n) === 0n ? y : P - y;
  return [x, evenY, 1n];
}

export function hexToBytes(hex) {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

export function bytesToHex(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

function bytesToBigInt(bytes) {
  let n = 0n;
  for (let i = 0; i < bytes.length; i++) {
    n = (n << 8n) | BigInt(bytes[i]);
  }
  return n;
}

async function sha256(bytes) {
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return new Uint8Array(digest);
}

async function taggedHash(tag, ...chunks) {
  const tagHash = await sha256(textEncoder.encode(tag));
  let totalLen = tagHash.length * 2;
  for (const c of chunks) totalLen += c.length;
  const buf = new Uint8Array(totalLen);
  buf.set(tagHash, 0);
  buf.set(tagHash, tagHash.length);
  let offset = tagHash.length * 2;
  for (const c of chunks) {
    buf.set(c, offset);
    offset += c.length;
  }
  return sha256(buf);
}

/**
 * Verifica assinatura Schnorr BIP-340 (`sigHex`: 128 hex, `msgHex`: 64 hex, `pubkeyHex`: 64 hex).
 */
export async function verifySchnorrBip340(sigHex, msgHex, pubkeyHex) {
  const sigNorm = String(sigHex || '').toLowerCase();
  const msgNorm = String(msgHex || '').toLowerCase();
  const pkNorm = String(pubkeyHex || '').toLowerCase();
  if (!HEX128_RE.test(sigNorm) || !HEX64_RE.test(msgNorm) || !HEX64_RE.test(pkNorm)) {
    return false;
  }

  const sigBytes = hexToBytes(sigNorm);
  const msgBytes = hexToBytes(msgNorm);
  const pkBytes = hexToBytes(pkNorm);

  const P_pt = liftX(bytesToBigInt(pkBytes));
  if (!P_pt) return false;

  const rBytes = sigBytes.subarray(0, 32);
  const r = bytesToBigInt(rBytes);
  const s = bytesToBigInt(sigBytes.subarray(32, 64));
  if (r >= P || s >= N) return false;

  const eBytes = await taggedHash('BIP0340/challenge', rBytes, pkBytes, msgBytes);
  const e = mod(bytesToBigInt(eBytes), N);

  const sG = pointMul([Gx, Gy, 1n], s);
  const negEP = pointMul(P_pt, mod(N - e, N));
  const R = toAffine(pointAdd(sG, negEP));
  if (!R) return false;
  if ((R[1] & 1n) !== 0n) return false;
  return R[0] === r;
}

/**
 * Calcula e verifica o `id` NIP-01 + assinatura Schnorr BIP-340 de um evento NOSTR.
 */
export async function verifyNostrEventSignature(evt) {
  if (!evt || typeof evt !== 'object') return false;
  const id = String(evt.id || '').toLowerCase();
  const pubkey = String(evt.pubkey || '').toLowerCase();
  const sig = String(evt.sig || '').toLowerCase();
  const createdAt = evt.created_at;
  const kind = evt.kind;
  const tags = evt.tags;
  const content = evt.content;

  if (
    !HEX64_RE.test(id) ||
    !HEX64_RE.test(pubkey) ||
    !HEX128_RE.test(sig) ||
    !Number.isInteger(createdAt) ||
    !Number.isInteger(kind) ||
    !Array.isArray(tags) ||
    typeof content !== 'string'
  ) {
    return false;
  }

  const serialized = JSON.stringify([0, pubkey, createdAt, kind, tags, content]);
  const computedId = bytesToHex(await sha256(textEncoder.encode(serialized)));
  if (computedId !== id) return false;

  return verifySchnorrBip340(sig, computedId, pubkey);
}

/**
 * Valida cabeçalho `Authorization: Nostr <base64(kind_27235)>` segundo NIP-98.
 *
 * Retorno:
 * - `{ status: 'none' }` se não houver cabeçalho Authorization;
 * - `{ status: 'valid', pubkey, eventId }` se assinatura + URL + método + janela temporal forem válidos;
 * - `{ status: 'invalid', reason }` se houver cabeçalho Authorization mas falhar qualquer checagem.
 */
export async function verifyNip98Request(request, { nowSec } = {}) {
  const auth = request.headers.get('Authorization');
  if (!auth || !auth.trim()) {
    return { status: 'none' };
  }
  if (!auth.startsWith('Nostr ')) {
    return { status: 'invalid', reason: 'unsupported_scheme' };
  }

  let evt;
  try {
    const rawJson = atob(auth.slice(6).trim());
    evt = JSON.parse(rawJson);
  } catch {
    return { status: 'invalid', reason: 'malformed_base64_or_json' };
  }

  if (!evt || evt.kind !== 27235) {
    return { status: 'invalid', reason: 'invalid_kind' };
  }

  const pubkey = String(evt.pubkey || '').toLowerCase();
  if (!HEX64_RE.test(pubkey)) {
    return { status: 'invalid', reason: 'invalid_pubkey' };
  }

  const now = Number.isInteger(nowSec) ? nowSec : Math.floor(Date.now() / 1000);
  const createdAt = Number(evt.created_at || 0);
  if (Math.abs(now - createdAt) > 120) {
    return { status: 'invalid', reason: 'expired_timestamp' };
  }

  const tags = Array.isArray(evt.tags) ? evt.tags : [];
  const uTag = tags.find((t) => Array.isArray(t) && t[0] === 'u')?.[1];
  const methodTag = tags.find((t) => Array.isArray(t) && t[0] === 'method')?.[1];
  if (!uTag || !methodTag) {
    return { status: 'invalid', reason: 'missing_nip98_tags' };
  }
  if (String(methodTag).toUpperCase() !== request.method.toUpperCase()) {
    return { status: 'invalid', reason: 'method_mismatch' };
  }

  try {
    const reqUrl = new URL(request.url);
    const tagUrl = new URL(String(uTag));
    if (reqUrl.origin !== tagUrl.origin || reqUrl.pathname !== tagUrl.pathname) {
      return { status: 'invalid', reason: 'url_mismatch' };
    }
  } catch {
    return { status: 'invalid', reason: 'invalid_url_tag' };
  }

  const sigValid = await verifyNostrEventSignature(evt);
  if (!sigValid) {
    return { status: 'invalid', reason: 'invalid_signature' };
  }

  return {
    status: 'valid',
    pubkey,
    eventId: String(evt.id).toLowerCase(),
  };
}

import assert from 'node:assert/strict';
import {
  verifyNip98Request,
  verifyNostrEventSignature,
  verifySchnorrBip340,
} from './src/nip98.js';

// Vetores oficiais da especificação BIP-340 (Bitcoin Core / bip-0340/test-vectors.csv)
const BIP340_VECTOR_0 = {
  pk: 'f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9',
  msg: '0000000000000000000000000000000000000000000000000000000000000000',
  sig: 'e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0',
};

const BIP340_VECTOR_1 = {
  pk: 'dff1d77f2a671c5f36183726db2341be58feae1da2deced843240f7b502ba659',
  msg: '243f6a8885a308d313198a2e03707344a4093822299f31d0082efa98ec4e6c89',
  sig: '6896bd60eeae296db48a229ff71dfe071bde413e6d43f917dc8dcf8c78de33418906d11ac976abccb20b091292bff4ea897efcb639ea871cfa95f6de339e4b0a',
};

// 1. Vetores válidos BIP-340
assert.equal(
  await verifySchnorrBip340(BIP340_VECTOR_0.sig, BIP340_VECTOR_0.msg, BIP340_VECTOR_0.pk),
  true,
  'BIP-340 vector 0 must verify',
);
assert.equal(
  await verifySchnorrBip340(BIP340_VECTOR_1.sig, BIP340_VECTOR_1.msg, BIP340_VECTOR_1.pk),
  true,
  'BIP-340 vector 1 must verify',
);

// 2. Assinatura adulterada (1 bit invertido) deve falhar
const tamperedSig =
  (BIP340_VECTOR_0.sig.startsWith('e') ? 'f' : 'e') + BIP340_VECTOR_0.sig.slice(1);
assert.equal(
  await verifySchnorrBip340(tamperedSig, BIP340_VECTOR_0.msg, BIP340_VECTOR_0.pk),
  false,
  'Tampered signature must be rejected',
);

// 3. Pubkey diferente (forjamento de assinante Plus) deve falhar
assert.equal(
  await verifySchnorrBip340(BIP340_VECTOR_0.sig, BIP340_VECTOR_0.msg, BIP340_VECTOR_1.pk),
  false,
  'Mismatched pubkey must be rejected',
);

// 4. Evento NIP-98 forjado (sem assinatura válida) deve retornar status=invalid
const forgedEvent = {
  id: '1'.repeat(64),
  pubkey: BIP340_VECTOR_0.pk,
  created_at: 1700000000,
  kind: 27235,
  tags: [
    ['u', 'https://daostream-gateway.dao-do-stream.workers.dev/v1/session'],
    ['method', 'GET'],
  ],
  content: '',
  sig: BIP340_VECTOR_0.sig,
};
assert.equal(await verifyNostrEventSignature(forgedEvent), false);

const forgedReq = new Request(
  'https://daostream-gateway.dao-do-stream.workers.dev/v1/session',
  {
    method: 'GET',
    headers: {
      Authorization: `Nostr ${btoa(JSON.stringify(forgedEvent))}`,
    },
  },
);
const forgedRes = await verifyNip98Request(forgedReq, { nowSec: 1700000005 });
assert.equal(forgedRes.status, 'invalid');
assert.equal(forgedRes.reason, 'invalid_signature');

// 5. Request sem Authorization deve retornar status=none (sessão anônima permitida)
const anonReq = new Request(
  'https://daostream-gateway.dao-do-stream.workers.dev/v1/session',
  { method: 'GET' },
);
const anonRes = await verifyNip98Request(anonReq);
assert.equal(anonRes.status, 'none');

console.log('ALL BIP-340 + NIP-98 WORKER CRYPTO TESTS PASSED!');

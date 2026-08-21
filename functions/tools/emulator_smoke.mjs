// Emulator round-trip for the pressHook function — verifies the HTTP wiring
// and the security-critical status codes over real HTTP against the Firestore
// emulator. Run via `firebase emulators:exec` (which sets the emulator env and
// the project). FCM fan-out itself is NOT emulated, so the correct-secret real
// event is only asserted to get PAST auth (200/500), not to deliver.
import crypto from 'node:crypto';
import admin from 'firebase-admin';

const PROJECT = process.env.GCLOUD_PROJECT || 'demo-presspilot';
const REGION = 'asia-south1';

admin.initializeApp({ projectId: PROJECT });
const db = admin.firestore();

const secret = 'emu-secret-value';
const secretHash = crypto.createHash('sha256').update(secret).digest('hex');
const relayId = 'emu-relay';

await db.collection('relays').doc(relayId).set({
  secretHash,
  fcmTokens: ['fake-token'],
  events: ['Site Status Update'],
  profileKey: 'server|team|email',
  region: REGION,
  createdAt: new Date(),
});

const base = `http://127.0.0.1:5001/${PROJECT}/${REGION}/pressHook`;

async function post(id, secretHeader, body) {
  const headers = { 'Content-Type': 'application/json' };
  if (secretHeader != null) headers['X-Webhook-Secret'] = secretHeader;
  const res = await fetch(`${base}/${id}`, {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
  });
  return res.status;
}

const realEvent = { event: 'Site Status Update', data: { name: 's1', status: 'Broken' } };

const results = {
  validate: await post(relayId, secret, { event: 'Webhook Validate', data: {} }),
  tampered: await post(relayId, 'wrong-secret', realEvent),
  missing: await post(relayId, null, realEvent),
  unknown: await post('no-such-relay', secret, realEvent),
  authPass: await post(relayId, secret, realEvent),
};

console.log('results:', JSON.stringify(results));

const checks = [
  ['Webhook Validate → 200', results.validate === 200],
  ['tampered secret → 401', results.tampered === 401],
  ['missing secret → 401', results.missing === 401],
  ['unknown relay → 404 (kill switch)', results.unknown === 404],
  ['correct secret passes auth (not 401/404)', results.authPass !== 401 && results.authPass !== 404],
];

let ok = true;
for (const [label, pass] of checks) {
  console.log(`${pass ? 'PASS' : 'FAIL'}  ${label}`);
  if (!pass) ok = false;
}

console.log(ok ? '\nEMULATOR SMOKE PASS' : '\nEMULATOR SMOKE FAIL');
process.exit(ok ? 0 : 1);

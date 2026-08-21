'use strict';

const { test } = require('node:test');
const assert = require('node:assert');

const {
  EVENTS,
  sha256Hex,
  verifySecret,
  mapEvent,
} = require('../relay');

test('verifySecret accepts the matching secret', () => {
  const secret = 'super-secret-value-123';
  const hash = sha256Hex(secret);
  assert.strictEqual(verifySecret(secret, hash), true);
});

test('verifySecret rejects a tampered secret (401 path)', () => {
  const hash = sha256Hex('the-real-secret');
  assert.strictEqual(verifySecret('the-real-secret-x', hash), false);
  assert.strictEqual(verifySecret('', hash), false);
});

test('verifySecret rejects missing/non-string inputs', () => {
  const hash = sha256Hex('x');
  assert.strictEqual(verifySecret(undefined, hash), false);
  assert.strictEqual(verifySecret('x', undefined), false);
  assert.strictEqual(verifySecret('x', 'not-hex-and-wrong-length'), false);
});

test('mapEvent: Site Status Update (bad status) → site alert', () => {
  const msg = mapEvent(EVENTS.SITE_STATUS, { name: 'demo.frappe.cloud', status: 'Broken' });
  assert.strictEqual(msg.data.kind, 'site');
  assert.strictEqual(msg.data.name, 'demo.frappe.cloud');
  assert.strictEqual(msg.data.status, 'Broken');
  assert.strictEqual(msg.data.severity, 'alert');
  assert.strictEqual(msg.data.route, '/sites/demo.frappe.cloud');
});

test('mapEvent: Site Status Update (Active) → recovery, update severity', () => {
  const msg = mapEvent(EVENTS.SITE_STATUS, { name: 'demo', status: 'Active' });
  assert.strictEqual(msg.data.severity, 'update');
  assert.strictEqual(msg.data.route, '/sites/demo');
});

test('mapEvent: Bench Deploy failure → deploy route + alert', () => {
  const msg = mapEvent(EVENTS.BENCH_DEPLOY, {
    name: 'build-123',
    status: 'Failure',
    group: 'bench-group-1',
  });
  assert.strictEqual(msg.data.kind, 'deploy');
  assert.strictEqual(msg.data.severity, 'alert');
  assert.strictEqual(msg.data.route, '/benches/bench-group-1/deploy?build=build-123');
});

test('mapEvent: Bench Status Update → bench route', () => {
  const msg = mapEvent(EVENTS.BENCH_STATUS, { name: 'bench-1', status: 'Active', group: 'g1' });
  assert.strictEqual(msg.data.kind, 'bench');
  assert.strictEqual(msg.data.route, '/benches/g1');
});

test('mapEvent: Site Plan Change → site route, update severity', () => {
  const msg = mapEvent(EVENTS.SITE_PLAN, { name: 'demo', status: 'Standard' });
  assert.strictEqual(msg.data.kind, 'site');
  assert.strictEqual(msg.data.severity, 'update');
  assert.strictEqual(msg.data.route, '/sites/demo');
});

test('mapEvent: every data value is a string (FCM requirement)', () => {
  const msg = mapEvent(EVENTS.SITE_STATUS, { name: 'demo', status: 'Broken' });
  for (const [key, value] of Object.entries(msg.data)) {
    assert.strictEqual(typeof value, 'string', `data.${key} must be a string`);
  }
});

test('mapEvent: unknown event → null (no-op)', () => {
  assert.strictEqual(mapEvent('Some Other Event', { name: 'x' }), null);
  assert.strictEqual(mapEvent('Webhook Validate', {}), null);
});

test('mapEvent: missing data is tolerated', () => {
  const msg = mapEvent(EVENTS.SITE_STATUS, undefined);
  assert.strictEqual(msg.data.name, '');
  assert.strictEqual(msg.data.route, '/notifications');
});

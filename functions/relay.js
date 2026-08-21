'use strict';

// Pure relay helpers — no firebase-admin import, so they run under `node
// --test` with zero setup. index.js wires these into the HTTPS function.

const crypto = require('crypto');

// Press Webhook Event titles (fixtures on the server). These are the exact
// strings Press sends in the webhook body's `event` field.
const EVENTS = {
  SITE_STATUS: 'Site Status Update',
  SITE_PLAN: 'Site Plan Change',
  BENCH_DEPLOY: 'Bench Deploy Status Update',
  BENCH_STATUS: 'Bench Status Update',
};

// The validation ping Press POSTs when a webhook is registered/updated.
const VALIDATE_EVENT = 'Webhook Validate';

// Site statuses the app treats as "bad" (mirrors alert_engine.dart) — used to
// pick the high-importance channel client-side via the `severity` field.
const BAD_STATUSES = new Set(['Broken', 'Suspended', 'Inactive']);

function sha256Hex(value) {
  return crypto.createHash('sha256').update(String(value), 'utf8').digest('hex');
}

// Constant-time comparison of a presented raw secret against the stored
// sha256 hex hash. Press authenticates deliveries with the raw secret in the
// `X-Webhook-Secret` header (NOT an HMAC — verified against press source), so
// we hash what we receive and compare to what we stored.
function verifySecret(presentedSecret, storedHashHex) {
  if (typeof presentedSecret !== 'string' || typeof storedHashHex !== 'string') {
    return false;
  }
  let a;
  let b;
  try {
    a = Buffer.from(sha256Hex(presentedSecret), 'hex');
    b = Buffer.from(storedHashHex, 'hex');
  } catch (_) {
    return false;
  }
  if (a.length === 0 || a.length !== b.length) {
    return false;
  }
  return crypto.timingSafeEqual(a, b);
}

function str(value) {
  return value === null || value === undefined ? '' : String(value);
}

function enc(value) {
  return encodeURIComponent(str(value));
}

function deployIsFailure(status) {
  const s = str(status).toLowerCase();
  return s.includes('fail') || s.includes('error');
}

// Maps a Press webhook body `{event, data}` to a compact FCM data message.
// `data` carries the doc's dashboard_fields; only `name` and `status` are
// guaranteed present, so everything else is best-effort. Every value in the
// returned `data` map is a string (an FCM data-message requirement).
// Returns null for events we don't relay.
function mapEvent(event, rawData) {
  const data = rawData && typeof rawData === 'object' ? rawData : {};
  const name = str(data.name);
  const status = str(data.status);
  const group = str(data.group || data.release_group || data.bench);

  switch (event) {
    case EVENTS.SITE_STATUS: {
      const bad = BAD_STATUSES.has(status);
      return message({
        kind: 'site',
        event,
        name,
        status,
        route: name ? `/sites/${enc(name)}` : '/notifications',
        severity: bad ? 'alert' : 'update',
        title: bad ? 'Site ' + status.toLowerCase() : 'Site recovered',
        body: name ? `${name} is now ${status || 'updated'}.` : 'A site changed status.',
      });
    }
    case EVENTS.SITE_PLAN: {
      return message({
        kind: 'site',
        event,
        name,
        status,
        route: name ? `/sites/${enc(name)}` : '/notifications',
        severity: 'update',
        title: 'Plan changed',
        body: name ? `${name} plan changed${status ? ' to ' + status : ''}.` : 'A site plan changed.',
      });
    }
    case EVENTS.BENCH_DEPLOY: {
      const failed = deployIsFailure(status);
      const label = group || name;
      return message({
        kind: 'deploy',
        event,
        name,
        status,
        group,
        route: group ? `/benches/${enc(group)}/deploy?build=${enc(name)}` : '/notifications',
        severity: failed ? 'alert' : 'update',
        title: failed ? 'Deploy failed' : 'Deploy ' + (status ? status.toLowerCase() : 'update'),
        body: label ? `${label}: deploy ${status || 'updated'}.` : 'A deploy changed status.',
      });
    }
    case EVENTS.BENCH_STATUS: {
      const label = group || name;
      return message({
        kind: 'bench',
        event,
        name,
        status,
        group,
        route: label ? `/benches/${enc(label)}` : '/notifications',
        severity: 'update',
        title: 'Bench status',
        body: label ? `${label} is now ${status || 'updated'}.` : 'A bench changed status.',
      });
    }
    default:
      return null;
  }
}

// Builds the { title, body, data } envelope, coercing every data value to a
// string as FCM requires.
function message(fields) {
  const data = {};
  for (const key of Object.keys(fields)) {
    data[key] = str(fields[key]);
  }
  return { title: str(fields.title), body: str(fields.body), data };
}

module.exports = {
  EVENTS,
  VALIDATE_EVENT,
  BAD_STATUSES,
  sha256Hex,
  verifySecret,
  mapEvent,
};

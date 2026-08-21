'use strict';

// PressPilot webhook → FCM relay (roadmap phase 23).
//
// Press delivers events to https://asia-south1-presspilot-ttac.cloudfunctions
// .net/pressHook/<relayId>. We look up relays/<relayId> in Firestore, verify
// the raw shared secret Press sends in X-Webhook-Secret, map the event to a
// compact FCM data message, and fan it out to the relay's device tokens.
//
// Deleting the relay doc is the kill switch: the function then 404s and Press
// records failed attempts.

const { onRequest } = require('firebase-functions/v2/https');
const { setGlobalOptions } = require('firebase-functions/v2');
const logger = require('firebase-functions/logger');
const admin = require('firebase-admin');

const { verifySecret, mapEvent, VALIDATE_EVENT } = require('./relay');

admin.initializeApp();
// Co-located with Firestore (asia-south1). maxInstances caps runaway cost.
setGlobalOptions({ region: 'asia-south1', maxInstances: 10 });

// FCM error codes that mean the token is permanently dead and should be pruned.
const DEAD_TOKEN_CODES = new Set([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
  'messaging/invalid-argument',
]);

exports.pressHook = onRequest(async (req, res) => {
  // Path is /pressHook/<relayId> → req.path is /<relayId>. Take the last
  // non-empty segment so trailing slashes don't matter.
  const relayId = String(req.path || '')
    .split('/')
    .filter(Boolean)
    .pop();
  if (!relayId) {
    res.status(404).send('no relay id');
    return;
  }

  const db = admin.firestore();
  const ref = db.collection('relays').doc(relayId);
  const snap = await ref.get();
  if (!snap.exists) {
    // Kill switch: relay deleted → Press sees a 404 and stops (attempts fail).
    res.status(404).send('unknown relay');
    return;
  }
  const relay = snap.data() || {};

  // Raw-secret auth (constant-time). HTTPS protects the header in transit.
  if (!verifySecret(req.get('X-Webhook-Secret'), relay.secretHash)) {
    res.status(401).send('invalid secret');
    return;
  }

  const body = req.body && typeof req.body === 'object' ? req.body : {};
  const event = body.event;

  // Registration/heartbeat ping — Press requires a 2xx here or `add` fails.
  if (event === VALIDATE_EVENT) {
    res.status(200).send('ok');
    return;
  }

  // Only fan out subscribed events (Press already filters; belt-and-suspenders).
  if (
    Array.isArray(relay.events) &&
    relay.events.length > 0 &&
    !relay.events.includes(event)
  ) {
    res.status(200).send('event not subscribed');
    return;
  }

  const msg = mapEvent(event, body.data);
  if (!msg) {
    res.status(200).send('unmapped event');
    return;
  }

  const tokens = Array.isArray(relay.fcmTokens)
    ? relay.fcmTokens.filter((t) => typeof t === 'string' && t.length > 0)
    : [];
  if (tokens.length === 0) {
    res.status(200).send('no tokens');
    return;
  }

  let result;
  try {
    result = await admin.messaging().sendEachForMulticast({
      tokens,
      // Data-only so the app builds the notification itself (dedupe + deep
      // link + widget refresh happen client-side, same as the poll path).
      data: msg.data,
      android: { priority: 'high' },
      apns: {
        headers: { 'apns-priority': '5', 'apns-push-type': 'background' },
        payload: { aps: { 'content-available': 1 } },
      },
    });
  } catch (error) {
    logger.error('FCM fan-out failed', { relayId, error: String(error) });
    res.status(500).send('fan-out failed');
    return;
  }

  // Prune dead tokens so the relay doc stays clean.
  const stale = [];
  result.responses.forEach((r, i) => {
    if (!r.success && r.error && DEAD_TOKEN_CODES.has(r.error.code)) {
      stale.push(tokens[i]);
    }
  });
  if (stale.length > 0) {
    try {
      await ref.update({
        fcmTokens: admin.firestore.FieldValue.arrayRemove(...stale),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    } catch (error) {
      logger.warn('token prune failed', { relayId, error: String(error) });
    }
  }

  res
    .status(200)
    .json({ delivered: result.successCount, pruned: stale.length });
});

'use strict';

/**
 * Startmaxing subscription backend.
 *
 * The server is the only authority on whether a device may use Pro: it owns the
 * Razorpay credentials, it owns the trial record, and it is the only component
 * that can create or cancel a subscription.
 *
 * Three things this file deliberately does NOT do any more, all of which it used
 * to:
 *
 *   1. Mint a subscription locally when Razorpay was unreachable. It returned a
 *      `sub_sm_<timestamp>` record that the app treated as a real subscription,
 *      so a provider outage handed out free trials.
 *   2. Trust a bare user id. The id is `usr_` plus a base36 millisecond stamp —
 *      guessable — and it was the whole credential on every endpoint.
 *   3. Sign an entitlement payload with a shared HMAC secret that was also
 *      committed in this repository (and hardcoded as a fallback below it). A
 *      signature anyone can forge proves nothing, so it is gone. What protects
 *      an endpoint is the device token, checked on every request.
 */

const express = require('express');
const cors = require('cors');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
require('dotenv').config();

const app = express();

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

const PORT = Number(process.env.PORT || 4000);
const isProd = process.env.NODE_ENV === 'production';

const KEY_ID = process.env.RAZORPAY_KEY_ID;
const KEY_SECRET = process.env.RAZORPAY_KEY_SECRET;
const WEBHOOK_SECRET = process.env.RAZORPAY_WEBHOOK_SECRET;

// No fallback values. The previous defaults put a live-shaped key secret, the
// webhook secret and the entitlement signing secret in the repository, which
// meant a forged webhook body could pass the signature check. An app that takes
// money has to refuse to start rather than run on a secret an attacker has.
const REQUIRED_SECRETS = {
  RAZORPAY_KEY_ID: KEY_ID,
  RAZORPAY_KEY_SECRET: KEY_SECRET,
  RAZORPAY_WEBHOOK_SECRET: WEBHOOK_SECRET,
};
const missingSecrets = Object.entries(REQUIRED_SECRETS)
  .filter(([, value]) => !value || value.trim() === '')
  .map(([name]) => name);
if (missingSecrets.length > 0) {
  console.error(
    `FATAL: missing required environment variable(s): ${missingSecrets.join(', ')}. ` +
      'Copy backend/.env.example to backend/.env and fill them in.',
  );
  process.exit(1);
}

// The plan id lives here and nowhere else. It used to be hardcoded in this file
// *and* again in the Flutter client with a different value, so the two paths
// created subscriptions on different plans.
const PLAN_ID = process.env.RAZORPAY_PLAN_ID || 'plan_Tbwp5jt6Fh2SNx';
const RAZORPAY_API_BASE = (
  process.env.RAZORPAY_API_BASE || 'https://api.razorpay.com'
).replace(/\/+$/, '');

// How long the free trial lasts, in days.
const TRIAL_DAYS = Number(process.env.TRIAL_DAYS || 3);

// A native app sends no Origin header, so CORS is only relevant if this API is
// ever called from a browser. Default to emitting no CORS headers at all
// instead of `cors()`'s reflect-any-origin.
const CORS_ORIGINS = (process.env.CORS_ORIGINS || '')
  .split(',')
  .map((origin) => origin.trim())
  .filter(Boolean);

const DB_FILE = process.env.SUBSCRIPTIONS_DB_PATH
  ? path.resolve(process.env.SUBSCRIPTIONS_DB_PATH)
  : path.join(__dirname, 'subscriptions_db.json');

const PROVIDER_TIMEOUT_MS = Number(process.env.PROVIDER_TIMEOUT_MS || 8000);

// ---------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------

/**
 * userId -> subscription record. Each record carries the hash of the device
 * token that claimed it (`deviceTokenHash`), so the file never holds a bearer
 * credential in the clear.
 */
let subscriptions = {};

try {
  if (fs.existsSync(DB_FILE)) {
    const parsed = JSON.parse(fs.readFileSync(DB_FILE, 'utf8'));
    subscriptions = parsed && typeof parsed === 'object' ? parsed : {};
  }
} catch (e) {
  // Loud on purpose: continuing with an empty store silently re-creates every
  // subscription as a brand-new trial.
  console.error(
    `FATAL: could not read the subscription store at ${DB_FILE}: ${e.message}`,
  );
  process.exit(1);
}

/**
 * Writes the store atomically.
 *
 * `writeFileSync` truncates before writing, so a crash or a full disk mid-write
 * left a half-written JSON file that failed to parse on the next boot. A
 * temp-file-plus-rename cannot leave a partial file behind.
 *
 * Throws on failure. Silently swallowing the error is how a webhook could
 * report success while losing the subscription it had just been told about.
 */
function saveDb() {
  const tmp = `${DB_FILE}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(subscriptions, null, 2), 'utf8');
  fs.renameSync(tmp, DB_FILE);
}

function hashToken(token) {
  return crypto.createHash('sha256').update(token).digest('hex');
}

function timingSafeEquals(a, b) {
  const bufA = Buffer.from(String(a), 'utf8');
  const bufB = Buffer.from(String(b), 'utf8');
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

// ---------------------------------------------------------------------------
// Middleware
// ---------------------------------------------------------------------------

// The webhook needs the exact bytes Razorpay signed, so it gets its own raw
// parser. Reading them out of express.json's `verify` hook meant that any
// request whose content-type was not JSON left `req.rawBody` undefined and made
// the HMAC throw a 500 — which tells Razorpay to retry forever.
app.use('/api/webhook/razorpay', express.raw({ type: '*/*', limit: '1mb' }));

app.use(express.json({ limit: '64kb' }));

if (CORS_ORIGINS.length > 0) {
  app.use(cors({ origin: CORS_ORIGINS, methods: ['GET', 'POST'] }));
}

/** Fixed-window limiter, per IP. Enough to stop id enumeration and webhook floods. */
const rateBuckets = new Map();
function rateLimit({ windowMs, max }) {
  return (req, res, next) => {
    const key = `${req.ip}:${req.path}`;
    const now = Date.now();
    const bucket = rateBuckets.get(key);
    if (!bucket || now > bucket.resetAt) {
      rateBuckets.set(key, { count: 1, resetAt: now + windowMs });
      return next();
    }
    bucket.count += 1;
    if (bucket.count > max) {
      res.set('Retry-After', String(Math.ceil((bucket.resetAt - now) / 1000)));
      return res.status(429).json({ error: 'rate_limited' });
    }
    return next();
  };
}

const deviceTokenPattern = /^[0-9a-f]{32,128}$/i;

/**
 * Authenticates a request against a user id.
 *
 * The first well-formed token seen for a user id claims it; every later request
 * must present the same one. Returns the record when it exists, or null after
 * having already sent a response.
 */
function authenticateDevice(req, res, userId) {
  const token = req.header('x-device-token');
  if (!token || !deviceTokenPattern.test(token)) {
    res.status(401).json({ error: 'unauthorized' });
    return undefined;
  }

  const record = subscriptions[userId];
  if (!record) return null;

  const tokenHash = hashToken(token);
  if (!record.deviceTokenHash) {
    record.deviceTokenHash = tokenHash;
    saveDb();
    return record;
  }
  if (!timingSafeEquals(record.deviceTokenHash, tokenHash)) {
    res.status(403).json({ error: 'forbidden' });
    return undefined;
  }
  return record;
}

/** Finds a record by user id, or by email as a second line of defence. */
function findRecord(userId, normalizedEmail) {
  if (subscriptions[userId]) return subscriptions[userId];
  if (!normalizedEmail) return undefined;
  return Object.values(subscriptions).find(
    (s) =>
      s.customerEmail &&
      s.customerEmail.toLowerCase() === normalizedEmail,
  );
}

function recordEnd(record) {
  return record.currentPeriodEnd || record.trialEndDate || null;
}

function isLive(record) {
  const end = recordEnd(record);
  if (!end) return false;
  return new Date(end).getTime() > Date.now();
}

// ---------------------------------------------------------------------------
// Razorpay client
// ---------------------------------------------------------------------------

function authHeader() {
  return `Basic ${Buffer.from(`${KEY_ID}:${KEY_SECRET}`).toString('base64')}`;
}

/**
 * One request against the Razorpay API, always bounded.
 *
 * Node's global fetch has no default timeout; an unresponsive provider used to
 * hold the Express request open indefinitely while the client gave up on its
 * own short timeout — and then retried, creating a second subscription.
 */
async function razorpayRequest(pathname, { method = 'GET', body } = {}) {
  // SSRF guard: only https Razorpay API hosts, only /v1/ paths made of safe
  // characters. Provider ids interpolated by callers are alphanumeric
  // (sub_...), so anything else is rejected before fetch runs.
  if (!/^\/v1\/[A-Za-z0-9/_.-]*$/.test(pathname)) {
    throw new Error(`Refusing unexpected Razorpay path: ${pathname}`);
  }
  const base = new URL(RAZORPAY_API_BASE);
  if (base.protocol !== 'https:' || !base.hostname.endsWith('razorpay.com')) {
    throw new Error(`Refusing non-Razorpay API host: ${RAZORPAY_API_BASE}`);
  }
  return fetch(`${base.origin}${pathname}`, {
    method,
    headers: {
      Authorization: authHeader(),
      'Content-Type': 'application/json',
    },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(PROVIDER_TIMEOUT_MS),
  });
}

/** Razorpay's error body, or a status line, for logs and error messages. */
async function describeProviderResponse(response) {
  try {
    const text = await response.text();
    if (!text) return `HTTP ${response.status}`;
    try {
      const json = JSON.parse(text);
      const description =
        json?.error?.description || json?.error?.reason || null;
      return description
        ? `${description} (HTTP ${response.status})`
        : `HTTP ${response.status}`;
    } catch {
      return `HTTP ${response.status}`;
    }
  } catch {
    return `HTTP ${response.status}`;
  }
}

// ---------------------------------------------------------------------------
// Routes
// ---------------------------------------------------------------------------

app.get('/health', (req, res) => {
  res.json({
    status: 'ok',
    service: 'startmaxing-subscription-backend',
    planConfigured: Boolean(PLAN_ID),
    timestamp: new Date().toISOString(),
  });
});

/**
 * Creates a subscription for this device.
 *
 * A trial is granted exactly once per device or email. A device whose trial has
 * already run gets a paid subscription starting immediately, never a second
 * trial — the previous version's 409 guard checked only for the *existence* of a
 * record and, because its caller read 409 as success, both re-minted trials and
 * reopened dead subscriptions.
 */
app.post(
  '/api/subscription/create',
  rateLimit({ windowMs: 60_000, max: 20 }),
  async (req, res) => {
    const {
      userId,
      planTitle = 'Startmaxing Pro',
      customerEmail,
      customerContact,
    } = req.body || {};

    if (!userId || typeof userId !== 'string' || userId.length > 128) {
      return res.status(400).json({ error: 'userId is required' });
    }

    const authed = authenticateDevice(req, res, userId);
    if (authed === undefined) return undefined; // response already sent

    const normalizedEmail =
      typeof customerEmail === 'string' && customerEmail.trim()
        ? customerEmail.trim().toLowerCase()
        : null;

    // The device's own record, and the wider match used only to decide whether a
    // trial has been claimed (the same person may install on a second device).
    const sameDeviceRecord = subscriptions[userId];
    const record = findRecord(userId, normalizedEmail);
    if (record && isLive(record)) {
      // Distinct code so the client can tell "you are already subscribed" from
      // "this build cannot subscribe at all".
      return res.status(409).json({
        error: 'active_subscription',
        id: record.subscriptionId,
        userId: record.userId,
        status: record.status,
        trialEndDate: record.trialEndDate,
        currentPeriodEnd: record.currentPeriodEnd,
        key: KEY_ID,
      });
    }

    // A record that exists but is not live means this device has been here
    // before: it may subscribe again, but without another free trial.
    const trialAlreadyUsed = Boolean(
      record && (record.trialStartDate || record.trialEndDate),
    );
    const trialDays = trialAlreadyUsed ? 0 : TRIAL_DAYS;
    const deviceToken = req.header('x-device-token');

    const nowSeconds = Math.floor(Date.now() / 1000);
    const requestBody = {
      plan_id: PLAN_ID,
      total_count: 60,
      quantity: 1,
      customer_notify: 1,
      notes: {
        userId,
        plan: planTitle,
        trial_days: String(trialDays),
        customerEmail: normalizedEmail || '',
      },
    };
    if (trialDays > 0) {
      // Razorpay starts the plan after start_at, which is where the trial lives.
      requestBody.start_at = nowSeconds + trialDays * 86400;
    }

    let providerResponse;
    try {
      providerResponse = await razorpayRequest('/v1/subscriptions', {
        method: 'POST',
        body: requestBody,
      });
    } catch (err) {
      console.error('Razorpay subscription create failed:', err.message);
      return res.status(502).json({
        error: 'provider_unavailable',
        message: 'The payment provider could not be reached. Please try again.',
      });
    }

    if (!providerResponse.ok) {
      const detail = await describeProviderResponse(providerResponse);
      console.error('Razorpay rejected subscription create:', detail);
      return res.status(502).json({
        error: 'provider_rejected',
        message: 'The payment provider refused the subscription.',
      });
    }

    let data;
    try {
      data = await providerResponse.json();
    } catch (err) {
      console.error('Razorpay returned unreadable JSON:', err.message);
      return res.status(502).json({ error: 'provider_bad_response' });
    }

    if (!data || typeof data.id !== 'string') {
      console.error('Razorpay response had no subscription id');
      return res.status(502).json({ error: 'provider_bad_response' });
    }

    const trialEndDate =
      trialDays > 0
        ? new Date((nowSeconds + trialDays * 86400) * 1000).toISOString()
        : null;

    const updated = {
      userId,
      subscriptionId: data.id,
      status: trialDays > 0 ? 'trialing' : 'created',
      // Carried over (from this device or from the email match on another one)
      // so the "trial already used" decision is never lost by overwriting the
      // record.
      trialStartDate: trialAlreadyUsed
        ? record?.trialStartDate || new Date().toISOString()
        : new Date().toISOString(),
      trialEndDate: trialDays > 0 ? trialEndDate : record?.trialEndDate || null,
      currentPeriodEnd: trialDays > 0 ? trialEndDate : null,
      customerEmail: normalizedEmail,
      customerContact: customerContact || null,
      planName: planTitle,
      // Only ever this device's own binding. Taking it from an email match would
      // lock the new device out of its own subscription.
      deviceTokenHash: sameDeviceRecord?.deviceTokenHash || hashToken(deviceToken),
      createdAt: new Date().toISOString(),
    };

    subscriptions[userId] = updated;
    try {
      saveDb();
    } catch (err) {
      console.error('Could not persist the new subscription:', err.message);
      return res.status(500).json({ error: 'store_write_failed' });
    }

    return res.json({
      id: updated.subscriptionId,
      key: KEY_ID,
      userId,
      status: updated.status,
      trialDays,
      trialUsed: trialAlreadyUsed,
      trialEndDate: updated.trialEndDate,
      currentPeriodEnd: updated.currentPeriodEnd,
    });
  },
);

/**
 * Razorpay webhook.
 *
 * The signature is verified over the raw body. Events are de-duplicated on
 * `x-razorpay-event-id` because Razorpay retries deliveries.
 */
const processedEventIds = new Set();
const MAX_TRACKED_EVENTS = 500;

app.post('/api/webhook/razorpay', (req, res) => {
  const signature = req.headers['x-razorpay-signature'];
  if (!signature) {
    console.warn('Webhook received without x-razorpay-signature header');
    return res.status(400).json({ error: 'Missing webhook signature' });
  }

  const rawBody = Buffer.isBuffer(req.body) ? req.body : null;
  if (!rawBody || rawBody.length === 0) {
    // Previously this produced a TypeError inside createHmac and surfaced as a
    // 500, which tells Razorpay to keep retrying a request that can never work.
    console.warn('Webhook received with an empty or unreadable body');
    return res.status(400).json({ error: 'Missing webhook body' });
  }

  const expectedSignature = crypto
    .createHmac('sha256', WEBHOOK_SECRET)
    .update(rawBody)
    .digest('hex');

  if (!timingSafeEquals(signature, expectedSignature)) {
    console.error('Webhook signature mismatch!');
    return res.status(400).json({ error: 'Invalid webhook signature' });
  }

  let payload;
  try {
    payload = JSON.parse(rawBody.toString('utf8'));
  } catch (err) {
    console.error('Webhook body was signed but not valid JSON:', err.message);
    return res.status(400).json({ error: 'Invalid webhook body' });
  }

  const eventId = req.headers['x-razorpay-event-id'];
  if (eventId) {
    if (processedEventIds.has(eventId)) {
      return res.json({ received: true, duplicate: true });
    }
    if (processedEventIds.size >= MAX_TRACKED_EVENTS) {
      processedEventIds.clear();
    }
    processedEventIds.add(eventId);
  }

  const event = payload.event;
  const entity = payload.payload?.subscription?.entity;
  const userId = entity?.notes?.userId || payload.payload?.payment?.entity?.notes?.userId;
  console.log(`Razorpay webhook verified: ${event} for ${userId || 'unknown user'}`);

  const record = userId ? subscriptions[userId] : undefined;
  if (!record) {
    // Never silently ignored: an event we cannot attribute means the stored
    // state and the provider's state have diverged.
    console.error(
      `Webhook ${event} could not be attributed to a known subscription (userId=${userId}, subscriptionId=${entity?.id})`,
    );
    return res.json({ received: true, unhandled: true });
  }

  try {
    if (event === 'subscription.activated' || event === 'subscription.charged') {
      record.status = 'active';
      // `current_end` is the provider's own end-of-cycle timestamp and is the
      // authoritative one; `charge_at` is the next attempt and is used as a
      // fallback. Both are provider-supplied on purpose — this used to be the
      // only condition, and a payload without `charge_at` left an "active"
      // subscription with no end date, which `isLive` then read as expired.
      const periodEndSeconds = entity?.current_end || entity?.charge_at;
      if (periodEndSeconds) {
        record.currentPeriodEnd = new Date(periodEndSeconds * 1000).toISOString();
      } else {
        console.warn(
          `Webhook ${event} for ${userId} carried no current_end or charge_at; ` +
            'currentPeriodEnd left unchanged.',
        );
      }
      record.lastPaymentFailureAt = null;
      saveDb();
    } else if (event === 'subscription.cancelled') {
      record.status = 'cancelled';
      if (entity?.current_end) {
        record.currentPeriodEnd = new Date(entity.current_end * 1000).toISOString();
      }
      saveDb();
    } else if (event === 'subscription.halted') {
      // Halted means the provider has exhausted its retries.
      record.status = 'failedPayment';
      saveDb();
    } else if (event === 'payment.failed') {
      // Recorded, but access is NOT revoked here. A failed charge is retried
      // within the cycle, and dropping entitlement on the first failure took
      // Pro away from paying users. `subscription.halted` is the event that
      // means the retries are over.
      record.lastPaymentFailureAt = new Date().toISOString();
      record.paymentFailureCount = (record.paymentFailureCount || 0) + 1;
      saveDb();
    } else if (event === 'payment.captured') {
      record.lastPaymentFailureAt = null;
      saveDb();
    }
  } catch (err) {
    console.error('Webhook could not update the store:', err.message);
    return res.status(500).json({ error: 'store_write_failed' });
  }

  return res.json({ received: true });
});

/** Server-side entitlement and status lookup. */
app.get(
  '/api/subscription/status/:userId',
  rateLimit({ windowMs: 60_000, max: 60 }),
  (req, res) => {
    const { userId } = req.params;
    const record = authenticateDevice(req, res, userId);
    if (record === undefined) return undefined; // response already sent

    if (!record) {
      return res.json({
        userId,
        isProActive: false,
        status: 'none',
        trialDaysRemaining: 0,
      });
    }

    let computedStatus = record.status;
    if (
      (computedStatus === 'trialing' || computedStatus === 'cancelled') &&
      !isLive(record)
    ) {
      computedStatus = 'expired';
      record.status = 'expired';
      try {
        saveDb();
      } catch (err) {
        console.error('Could not persist the expiry:', err.message);
      }
    }

    const live = isLive(record);
    const isProActive =
      (computedStatus === 'active' ||
        computedStatus === 'trialing' ||
        computedStatus === 'cancelled') &&
      live;

    const end = recordEnd(record);
    const trialDaysRemaining =
      end && live ? Math.max(0, Math.ceil((new Date(end).getTime() - Date.now()) / 86_400_000)) : 0;

    return res.json({
      userId,
      isProActive,
      status: computedStatus,
      trialStartDate: record.trialStartDate,
      trialEndDate: record.trialEndDate,
      currentPeriodEnd: record.currentPeriodEnd,
      subscriptionId: record.subscriptionId,
      trialDaysRemaining,
    });
  },
);

/**
 * Cancels the recurring subscription at the end of the current cycle.
 *
 * The provider is called FIRST, and the local record only changes once it
 * agrees. The old order marked the subscription cancelled, then fired the
 * provider call without checking its response — so a user could be told they
 * had cancelled while the mandate stayed live and kept charging.
 */
app.post(
  '/api/subscription/cancel',
  rateLimit({ windowMs: 60_000, max: 10 }),
  async (req, res) => {
    const { userId, subscriptionId } = req.body || {};

    if (!userId || typeof userId !== 'string') {
      return res.status(400).json({ error: 'userId is required' });
    }

    const record = authenticateDevice(req, res, userId);
    if (record === undefined) return undefined; // response already sent
    if (!record) {
      return res.status(404).json({ error: 'not_found' });
    }

    if (record.status === 'cancelled') {
      // Idempotent: the provider rejects a second cancel.
      return res.json({ success: true, status: 'cancelled', alreadyCancelled: true });
    }

    const providerSubscriptionId = subscriptionId || record.subscriptionId;
    const isProviderManaged =
      typeof providerSubscriptionId === 'string' &&
      providerSubscriptionId.startsWith('sub_') &&
      !providerSubscriptionId.startsWith('sub_sm_');

    if (isProviderManaged) {
      let providerResponse;
      try {
        providerResponse = await razorpayRequest(
          `/v1/subscriptions/${providerSubscriptionId}/cancel`,
          { method: 'POST', body: { cancel_at_cycle_end: 1 } },
        );
      } catch (err) {
        console.error('Razorpay cancellation request failed:', err.message);
        return res.status(502).json({
          error: 'provider_unavailable',
          message: 'The payment provider could not be reached. Nothing has changed.',
        });
      }

      if (!providerResponse.ok) {
        const detail = await describeProviderResponse(providerResponse);
        console.error('Razorpay refused the cancellation:', detail);
        return res.status(502).json({
          error: 'provider_rejected',
          message: 'The payment provider refused the cancellation. Nothing has changed.',
        });
      }
    }

    record.status = 'cancelled';
    record.cancelledAt = new Date().toISOString();
    try {
      saveDb();
    } catch (err) {
      console.error('Cancellation succeeded but could not be persisted:', err.message);
      return res.status(500).json({ error: 'store_write_failed' });
    }

    return res.json({ success: true, status: 'cancelled' });
  },
);

app.use((req, res) => {
  res.status(404).json({ error: 'not_found' });
});

// ---------------------------------------------------------------------------
// Start
// ---------------------------------------------------------------------------

if (require.main === module) {
  app.listen(PORT, '0.0.0.0', () => {
    console.log(`Startmaxing Subscription Backend running on port ${PORT}`);
    console.log(`  plan id: ${PLAN_ID}`);
    console.log(`  trial:   ${TRIAL_DAYS} day(s)`);
    console.log(`  store:   ${DB_FILE}`);
    if (!isProd) {
      console.log('  NODE_ENV is not production — using the values from .env as-is.');
    }
  });
}

module.exports = { app, subscriptions, isLive, recordEnd, saveDb };

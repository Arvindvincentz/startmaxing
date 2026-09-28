'use strict';

/**
 * End-to-end tests for the subscription backend.
 *
 * The previous suite re-declared copies of the functions it was testing and
 * asserted against those, so it passed with every bug in `server.js` intact —
 * including the free-trial re-mint and the webhook 500. These tests drive the
 * real Express app over HTTP and stub Razorpay with a local server, which is the
 * only way to assert what is actually sent to the provider.
 */

const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

// ---------------------------------------------------------------------------
// Configuration — must happen before `require('../server')`, which reads its
// config at load time and exits when a required secret is missing.
// ---------------------------------------------------------------------------

// Test-only fixtures, never real secrets: an env override wins, otherwise an
// obviously fake value is used so nothing real-looking is hardcoded here.
const WEBHOOK_SECRET = process.env.RAZORPAY_WEBHOOK_SECRET || 'unit_test_webhook_secret_do_not_use';
const TEST_DB_PATH = path.join(
  os.tmpdir(),
  `startmaxing-subscriptions-test-${process.pid}.json`,
);

process.env.NODE_ENV = 'test';
process.env.RAZORPAY_KEY_ID = process.env.RAZORPAY_KEY_ID || 'rzp_test_unit';
process.env.RAZORPAY_KEY_SECRET =
  process.env.RAZORPAY_KEY_SECRET || 'unit_test_key_secret';
process.env.RAZORPAY_WEBHOOK_SECRET = WEBHOOK_SECRET;
process.env.SUBSCRIPTIONS_DB_PATH = TEST_DB_PATH;
process.env.CORS_ORIGINS = '';
process.env.PROVIDER_TIMEOUT_MS = '2000';
process.env.TRIAL_DAYS = '3';

// ---------------------------------------------------------------------------
// A stand-in for api.razorpay.com.
// ---------------------------------------------------------------------------

const providerCalls = [];
let providerMode = 'ok';

const providerStub = http.createServer((req, res) => {
  let raw = '';
  req.on('data', (chunk) => {
    raw += chunk;
  });
  req.on('end', () => {
    if (providerMode === 'unreachable') {
      req.socket.destroy();
      return;
    }
    if (providerMode === 'reject') {
      res.writeHead(400, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: { description: 'bad plan' } }));
      return;
    }

    let parsed = null;
    try {
      parsed = raw ? JSON.parse(raw) : null;
    } catch {
      parsed = null;
    }
    providerCalls.push({ method: req.method, url: req.url, body: parsed });

    res.writeHead(200, { 'Content-Type': 'application/json' });
    if (req.url.includes('/cancel')) {
      res.end(JSON.stringify({ id: 'sub_stub', status: 'cancelled' }));
      return;
    }
    res.end(JSON.stringify({ id: `sub_stub_${providerCalls.length}`, status: 'created' }));
  });
});

let appServer;
let baseUrl;

/// Assigned in the `before` hook, which is also where `../server` is first
/// required: the module reads `RAZORPAY_API_BASE` at load time, so it must not
/// be loaded before the stub below has a port. Requiring it at the top of this
/// file would silently point these tests at the real Razorpay API.
let subscriptions;

test.before(async () => {
  await new Promise((resolve) => providerStub.listen(0, '127.0.0.1', resolve));
  process.env.RAZORPAY_API_BASE = `http://127.0.0.1:${providerStub.address().port}`;

  const server = require('../server');
  subscriptions = server.subscriptions;
  await new Promise((resolve) => {
    appServer = server.app.listen(0, '127.0.0.1', resolve);
  });
  baseUrl = `http://127.0.0.1:${appServer.address().port}`;
});

test.after(async () => {
  await new Promise((resolve) => appServer.close(resolve));
  await new Promise((resolve) => providerStub.close(resolve));
  fs.rmSync(TEST_DB_PATH, { force: true });
  fs.rmSync(`${TEST_DB_PATH}.tmp`, { force: true });
});

const TOKEN_A = 'a'.repeat(64);
const TOKEN_B = 'b'.repeat(64);

function tokenFor(n) {
  return n.toString(16).padStart(64, '0');
}

function uniqueUser(label) {
  return `usr_test_${label}_${Date.now().toString(36)}_${Math.random()
    .toString(36)
    .slice(2, 8)}`;
}

async function post(pathname, body, token) {
  const headers = { 'Content-Type': 'application/json' };
  if (token) headers['x-device-token'] = token;
  const res = await fetch(`${baseUrl}${pathname}`, {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
  });
  return { status: res.status, body: await res.json().catch(() => null) };
}

async function get(pathname, token) {
  const headers = {};
  if (token) headers['x-device-token'] = token;
  const res = await fetch(`${baseUrl}${pathname}`, { headers });
  return { status: res.status, body: await res.json().catch(() => null) };
}

async function sendWebhook(rawBody, { signature, eventId } = {}) {
  const headers = { 'Content-Type': 'application/json' };
  if (signature) headers['x-razorpay-signature'] = signature;
  if (eventId) headers['x-razorpay-event-id'] = eventId;
  const res = await fetch(`${baseUrl}/api/webhook/razorpay`, {
    method: 'POST',
    headers,
    body: rawBody,
  });
  return { status: res.status, body: await res.json().catch(() => null) };
}

function sign(body) {
  return crypto.createHmac('sha256', WEBHOOK_SECRET).update(body).digest('hex');
}

/** Seeds a record directly, the way a completed webhook would have left it. */
function seed(userId, { live, token, trialUsed = true }) {
  const now = Date.now();
  const past = new Date(now - 86_400_000).toISOString();
  const future = new Date(now + 30 * 86_400_000).toISOString();
  subscriptions[userId] = {
    userId,
    subscriptionId: 'sub_sm_legacy',
    status: live ? 'trialing' : 'expired',
    trialStartDate: trialUsed ? past : undefined,
    trialEndDate: live ? future : past,
    currentPeriodEnd: live ? future : past,
    customerEmail: null,
    deviceTokenHash: token
      ? crypto.createHash('sha256').update(token).digest('hex')
      : undefined,
  };
  return subscriptions[userId];
}

// ---------------------------------------------------------------------------

test('health responds and reports the configured plan', async () => {
  const res = await get('/health');
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.status, 'ok');
});

test('the status endpoint requires a device token', async () => {
  const missing = await get('/api/subscription/status/usr_anyone');
  assert.strictEqual(missing.status, 401, 'a bare user id must not be enough');

  const malformed = await get('/api/subscription/status/usr_anyone', 'not-a-token');
  assert.strictEqual(malformed.status, 401);
});

test('an unknown device reports no entitlement and no signature', async () => {
  const res = await get(`/api/subscription/status/${uniqueUser('unknown')}`, TOKEN_A);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.isProActive, false);
  assert.strictEqual(res.body.status, 'none');
  // The HMAC "entitlement signature" is gone: its key was committed in this
  // repository, so it could be forged by anyone and the client never checked it.
  assert.strictEqual(res.body.signature, undefined);
});

test('the first token claims a user id and a different token is refused', async () => {
  const userId = uniqueUser('binding');
  seed(userId, { live: true });

  const first = await get(`/api/subscription/status/${userId}`, TOKEN_A);
  assert.strictEqual(first.status, 200);
  assert.strictEqual(first.body.isProActive, true);

  const second = await get(`/api/subscription/status/${userId}`, TOKEN_B);
  assert.strictEqual(second.status, 403, 'a second token must not read the record');
});

test('an expired record is reported as inactive', async () => {
  const userId = uniqueUser('expired');
  seed(userId, { live: false });
  const res = await get(`/api/subscription/status/${userId}`, TOKEN_A);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.status, 'expired');
  assert.strictEqual(res.body.isProActive, false);
});

test('a provider outage returns 502 and does NOT mint a local subscription', async () => {
  const userId = uniqueUser('outage');
  providerMode = 'unreachable';
  try {
    const res = await post(
      '/api/subscription/create',
      { userId, customerEmail: null },
      TOKEN_A,
    );
    assert.strictEqual(res.status, 502);
    assert.strictEqual(res.body.error, 'provider_unavailable');
  } finally {
    providerMode = 'ok';
  }

  // The old code answered a provider failure by inventing a `sub_sm_<timestamp>`
  // record and reporting it as a live trial.
  assert.strictEqual(
    subscriptions[userId],
    undefined,
    'no subscription may exist after a failed provider call',
  );
});

test('a fresh device is granted the configured trial with a future start', async () => {
  const userId = uniqueUser('fresh');
  providerCalls.length = 0;

  const res = await post('/api/subscription/create', { userId }, TOKEN_A);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.trialDays, 3);
  assert.strictEqual(res.body.trialUsed, false);
  assert.strictEqual(res.body.status, 'trialing');

  const forwarded = providerCalls.find((c) => c.url.includes('/subscriptions'));
  assert.ok(forwarded, 'the provider must have been called');
  assert.ok(forwarded.body.plan_id, 'a plan id must be sent');
  assert.ok(
    typeof forwarded.body.start_at === 'number',
    'a trial means the plan starts after the trial window',
  );
});

test('a device that already used its trial can subscribe but gets no second trial', async () => {
  const userId = uniqueUser('retrial');
  const token = tokenFor(0x1234);
  seed(userId, { live: false, token });
  providerCalls.length = 0;

  const res = await post('/api/subscription/create', { userId }, token);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.trialDays, 0);
  assert.strictEqual(res.body.trialUsed, true);

  const forwarded = providerCalls.find((c) => c.url.includes('/subscriptions'));
  assert.ok(forwarded, 'the provider must have been called');
  assert.strictEqual(
    forwarded.body.start_at,
    undefined,
    'a second trial must not be scheduled',
  );
});

test('a live subscription returns 409 with a distinguishable error code', async () => {
  const userId = uniqueUser('live');
  const token = tokenFor(0x5678);
  seed(userId, { live: true, token });

  const res = await post('/api/subscription/create', { userId }, token);
  assert.strictEqual(res.status, 409);
  assert.strictEqual(
    res.body.error,
    'active_subscription',
    'the client must be able to tell "already subscribed" apart from a failure',
  );
});

test('a refused cancellation changes nothing locally', async () => {
  const userId = uniqueUser('cancelrefused');
  const token = tokenFor(0x9abc);
  seed(userId, { live: true, token });

  providerMode = 'reject';
  try {
    const res = await post(
      '/api/subscription/cancel',
      { userId, subscriptionId: 'sub_from_provider' },
      token,
    );
    assert.strictEqual(res.status, 502);
    assert.strictEqual(res.body.error, 'provider_rejected');
  } finally {
    providerMode = 'ok';
  }

  const status = await get(`/api/subscription/status/${userId}`, token);
  assert.strictEqual(
    status.body.status,
    'trialing',
    'a failed cancellation must not mark the subscription cancelled',
  );
});

test('an accepted cancellation is recorded', async () => {
  const userId = uniqueUser('cancelok');
  const token = tokenFor(0xdef0);
  seed(userId, { live: true, token });

  const res = await post(
    '/api/subscription/cancel',
    { userId, subscriptionId: 'sub_from_provider' },
    token,
  );
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.success, true);

  const status = await get(`/api/subscription/status/${userId}`, token);
  assert.strictEqual(status.body.status, 'cancelled');
  assert.strictEqual(
    status.body.isProActive,
    true,
    'access continues until the period ends',
  );
});

test('a webhook with a bad signature is rejected', async () => {
  const body = JSON.stringify({ event: 'subscription.charged', payload: {} });
  const res = await sendWebhook(body, { signature: 'deadbeef' });
  assert.strictEqual(res.status, 400);
});

test('a signed webhook activates the subscription', async () => {
  const userId = uniqueUser('webhook');
  const token = tokenFor(0xabcd);
  seed(userId, { live: false, token });

  const body = JSON.stringify({
    event: 'subscription.charged',
    payload: {
      subscription: {
        entity: {
          id: 'sub_sm_legacy',
          notes: { userId },
          charge_at: Math.floor(Date.now() / 1000) + 30 * 86400,
        },
      },
    },
  });

  const res = await sendWebhook(body, { signature: sign(body), eventId: 'evt_test_1' });
  assert.strictEqual(res.status, 200);

  const status = await get(`/api/subscription/status/${userId}`, token);
  assert.strictEqual(status.body.status, 'active');
  assert.strictEqual(status.body.isProActive, true);
});

test('a repeated webhook event is de-duplicated', async () => {
  const body = JSON.stringify({ event: 'subscription.charged', payload: {} });
  const first = await sendWebhook(body, { signature: sign(body), eventId: 'evt_duplicate' });
  assert.strictEqual(first.status, 200);
  assert.notStrictEqual(first.body.duplicate, true);

  const second = await sendWebhook(body, { signature: sign(body), eventId: 'evt_duplicate' });
  assert.strictEqual(second.status, 200);
  assert.strictEqual(second.body.duplicate, true);
});

test('a signed but non-JSON webhook body is a 400, not a 500', async () => {
  const body = 'this is not json';
  const res = await sendWebhook(body, { signature: sign(body) });
  assert.strictEqual(res.status, 400);
});

test('a webhook with no body is a 400, not a 500', async () => {
  const res = await sendWebhook('', { signature: sign('') });
  assert.strictEqual(res.status, 400);
});

test('an unattributable webhook is acknowledged and logged, not dropped silently', async () => {
  const body = JSON.stringify({
    event: 'subscription.charged',
    payload: { subscription: { entity: { id: 'sub_unknown', notes: {} } } },
  });
  const res = await sendWebhook(body, { signature: sign(body) });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.unhandled, true);
});

test('payment.failed records the failure without revoking access', async () => {
  const userId = uniqueUser('failedpay');
  const token = tokenFor(0x1111);
  seed(userId, { live: true, token });

  const body = JSON.stringify({
    event: 'payment.failed',
    payload: { subscription: { entity: { id: 'sub_sm_legacy', notes: { userId } } } },
  });
  const res = await sendWebhook(body, { signature: sign(body) });
  assert.strictEqual(res.status, 200);

  const status = await get(`/api/subscription/status/${userId}`, token);
  assert.strictEqual(
    status.body.isProActive,
    true,
    'a retried charge within the cycle must not remove access',
  );
  assert.strictEqual(subscriptions[userId].paymentFailureCount, 1);
});

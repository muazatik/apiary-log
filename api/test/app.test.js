import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';
import { memoryStore } from '../src/store.js';
import { sign } from '../src/webhook.js';

const SECRET = 'test-secret';
let server;
let base;
let store;

before(async () => {
  store = memoryStore();
  const app = createApp({
    verifyToken: async (t) => {
      if (t === 'alice' || t === 'bob') return { id: t, name: t };
      throw new Error('bad');
    },
    store,
    presigner: { putUrl: async (k) => `https://s3.example/put/${k}`, getUrl: async (k) => `https://s3.example/get/${k}` },
    webhookSecret: SECRET,
    allowedOrigin: 'https://web.example',
  });
  server = app.listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const call = (path, { token, method = 'GET', body, headers = {} } = {}) =>
  fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers },
    body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
  });

test('rejects missing and invalid tokens', async () => {
  assert.equal((await call('/api/hives')).status, 401);
  assert.equal((await call('/api/hives', { token: 'mallory' })).status, 401);
});

test('hive + inspection + photo flow, with owner isolation', async () => {
  const hive = await (await call('/api/hives', { token: 'alice', method: 'POST', body: { name: 'Hive 1' } })).json();
  assert.equal((await call('/api/hives', { token: 'alice', method: 'POST', body: {} })).status, 400);
  assert.equal((await (await call('/api/hives', { token: 'bob' })).json()).length, 0);
  assert.equal((await call(`/api/hives/${hive.id}/inspections`, { token: 'bob' })).status, 404);

  const bad = await call(`/api/hives/${hive.id}/inspections`, {
    token: 'alice', method: 'POST', body: { date: 'yesterday', broodFrames: 3, temperament: 3 },
  });
  assert.equal(bad.status, 400);

  const insp = await (
    await call(`/api/hives/${hive.id}/inspections`, {
      token: 'alice', method: 'POST', body: { date: '2026-05-01', broodFrames: 6, temperament: 4, queenSeen: true },
    })
  ).json();

  const wrongType = await call(`/api/inspections/${insp.id}/photos`, {
    token: 'alice', method: 'POST', body: { contentType: 'image/gif', size: 10 },
  });
  assert.equal(wrongType.status, 400);

  const slot = await (
    await call(`/api/inspections/${insp.id}/photos`, {
      token: 'alice', method: 'POST', body: { contentType: 'image/jpeg', size: 1000 },
    })
  ).json();
  assert.match(slot.key, new RegExp(`^uploads/alice/${insp.id}/.+\\.jpg$`));

  // Lambda callback
  const payload = JSON.stringify({ key: slot.key, valid: true, size: 1000, width: 640, height: 480, sha256: 'ab' });
  const ts = String(Date.now());
  const forged = await call('/internal/photo-processed', {
    method: 'POST', body: payload, headers: { 'x-timestamp': ts, 'x-signature': 'sha256=00' },
  });
  assert.equal(forged.status, 401);
  const ok = await call('/internal/photo-processed', {
    method: 'POST', body: payload, headers: { 'x-timestamp': ts, 'x-signature': sign(SECRET, ts, payload) },
  });
  assert.equal(ok.status, 200);

  const list = await (await call(`/api/hives/${hive.id}/inspections`, { token: 'alice' })).json();
  assert.equal(list[0].photos[0].status, 'ready');
  assert.equal(list[0].photos[0].width, 640);
  assert.match(list[0].photos[0].url, /^https:\/\/s3\.example\/get\//);
});

test('stale webhook timestamps are rejected', async () => {
  const payload = JSON.stringify({ key: 'uploads/a/b/c.jpg', valid: false });
  const ts = String(Date.now() - 10 * 60 * 1000);
  const res = await call('/internal/photo-processed', {
    method: 'POST', body: payload, headers: { 'x-timestamp': ts, 'x-signature': sign(SECRET, ts, payload) },
  });
  assert.equal(res.status, 401);
});

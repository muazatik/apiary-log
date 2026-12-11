import { randomUUID } from 'node:crypto';
import express from 'express';
import cors from 'cors';
import { requireAuth } from './auth.js';
import { verify as verifyWebhook } from './webhook.js';
import { ALLOWED_TYPES, MAX_PHOTO_BYTES } from './s3.js';

const MAX_PHOTOS_PER_INSPECTION = 10;
const str = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

export function createApp({ verifyToken, store, presigner, webhookSecret, allowedOrigin }) {
  const app = express();
  app.disable('x-powered-by');
  app.use(cors({ origin: allowedOrigin ? [allowedOrigin] : false }));
  app.use(
    express.json({
      limit: '64kb',
      verify: (req, _res, buf) => {
        req.rawBody = buf.toString('utf8');
      },
    }),
  );

  app.get('/healthz', (_req, res) => res.json({ ok: true }));

  // Called by the AWS Lambda after it processed an uploaded photo. Authenticated with an HMAC
  // signature (shared secret lives in Key Vault on Azure and Secrets Manager on AWS).
  app.post('/internal/photo-processed', async (req, res, next) => {
    try {
      const ok = verifyWebhook(webhookSecret, {
        timestamp: req.get('x-timestamp'),
        signature: req.get('x-signature'),
        body: req.rawBody ?? '',
      });
      if (!ok) return res.status(401).json({ error: 'bad signature' });

      const parts = String(req.body?.key ?? '').split('/');
      if (parts.length !== 4 || parts[0] !== 'uploads') return res.status(400).json({ error: 'bad key' });
      const [, ownerId, inspectionId] = parts;
      const inspection = await store.getInspection(ownerId, inspectionId);
      const photo = inspection?.photos.find((p) => p.key === req.body.key);
      if (!photo) return res.status(404).json({ error: 'unknown photo' });

      if (req.body.valid) {
        Object.assign(photo, {
          status: 'ready',
          size: Number(req.body.size) || photo.size,
          width: Number(req.body.width) || null,
          height: Number(req.body.height) || null,
          sha256: str(req.body.sha256, 64),
          processedAt: new Date().toISOString(),
        });
      } else {
        Object.assign(photo, { status: 'rejected', reason: str(req.body.reason, 200) });
      }
      await store.putInspection(inspection);
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  const api = express.Router();
  api.use(requireAuth(verifyToken));

  api.get('/me', (req, res) => res.json(req.user));

  api.get('/hives', async (req, res) => res.json(await store.listHives(req.user.id)));

  api.post('/hives', async (req, res) => {
    const name = str(req.body?.name, 80);
    if (!name) return res.status(400).json({ error: 'name is required' });
    const hive = {
      id: randomUUID(),
      ownerId: req.user.id,
      name,
      location: str(req.body?.location, 120),
      createdAt: new Date().toISOString(),
    };
    await store.putHive(hive);
    res.status(201).json(hive);
  });

  api.delete('/hives/:id', async (req, res) => {
    if (!(await store.getHive(req.user.id, req.params.id))) return res.status(404).json({ error: 'not found' });
    await store.deleteHive(req.user.id, req.params.id);
    res.status(204).end();
  });

  api.get('/hives/:id/inspections', async (req, res) => {
    if (!(await store.getHive(req.user.id, req.params.id))) return res.status(404).json({ error: 'not found' });
    const items = await store.listInspections(req.user.id, req.params.id);
    for (const item of items) {
      await Promise.all(
        item.photos.filter((p) => p.status === 'ready').map(async (p) => (p.url = await presigner.getUrl(p.key))),
      );
    }
    res.json(items);
  });

  api.post('/hives/:id/inspections', async (req, res) => {
    if (!(await store.getHive(req.user.id, req.params.id))) return res.status(404).json({ error: 'not found' });
    const b = req.body ?? {};
    const date = str(b.date, 10);
    const brood = Number(b.broodFrames);
    const temper = Number(b.temperament);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return res.status(400).json({ error: 'date must be YYYY-MM-DD' });
    if (!Number.isInteger(brood) || brood < 0 || brood > 30) return res.status(400).json({ error: 'broodFrames 0-30' });
    if (!Number.isInteger(temper) || temper < 1 || temper > 5) return res.status(400).json({ error: 'temperament 1-5' });
    const inspection = {
      id: randomUUID(),
      ownerId: req.user.id,
      hiveId: req.params.id,
      date,
      queenSeen: Boolean(b.queenSeen),
      broodFrames: brood,
      temperament: temper,
      notes: str(b.notes, 2000),
      photos: [],
      createdAt: new Date().toISOString(),
    };
    await store.putInspection(inspection);
    res.status(201).json(inspection);
  });

  // Step 1 of an upload: reserve a photo slot and hand out a short-lived pre-signed S3 PUT URL.
  api.post('/inspections/:id/photos', async (req, res) => {
    const inspection = await store.getInspection(req.user.id, req.params.id);
    if (!inspection) return res.status(404).json({ error: 'not found' });
    const contentType = String(req.body?.contentType ?? '');
    const size = Number(req.body?.size);
    if (!ALLOWED_TYPES[contentType]) return res.status(400).json({ error: 'only JPEG and PNG are allowed' });
    if (!Number.isFinite(size) || size <= 0 || size > MAX_PHOTO_BYTES)
      return res.status(400).json({ error: 'photo must be 1 byte to 5 MB' });
    if (inspection.photos.length >= MAX_PHOTOS_PER_INSPECTION)
      return res.status(400).json({ error: 'too many photos' });

    const key = `uploads/${req.user.id}/${inspection.id}/${randomUUID()}.${ALLOWED_TYPES[contentType]}`;
    inspection.photos.push({ key, status: 'pending', contentType, size, createdAt: new Date().toISOString() });
    await store.putInspection(inspection);
    res.status(201).json({ key, uploadUrl: await presigner.putUrl(key, contentType) });
  });

  app.use('/api', api);

  // eslint-disable-next-line no-unused-vars
  app.use((err, _req, res, _next) => {
    console.error(err);
    res.status(500).json({ error: 'internal error' });
  });
  return app;
}

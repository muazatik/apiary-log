// AWS Lambda, triggered by S3 "ObjectCreated" events on the private photo bucket.
// Validates the upload (type, size, real image header), computes a checksum + dimensions and
// reports the result to the API running on Azure. Invalid files are deleted.
import { createHash } from 'node:crypto';
import { S3Client, GetObjectCommand, DeleteObjectCommand } from '@aws-sdk/client-s3';
import { SecretsManagerClient, GetSecretValueCommand } from '@aws-sdk/client-secrets-manager';
import { MAX_BYTES, parseImage, signBody } from './lib.mjs';

const s3 = new S3Client({});
const secrets = new SecretsManagerClient({});
let cachedSecret;

async function webhookSecret() {
  cachedSecret ??= (await secrets.send(new GetSecretValueCommand({ SecretId: process.env.WEBHOOK_SECRET_ARN }))).SecretString;
  return cachedSecret;
}

async function report(result) {
  const body = JSON.stringify(result);
  const timestamp = String(Date.now());
  const res = await fetch(`${process.env.API_BASE_URL}/internal/photo-processed`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'x-timestamp': timestamp,
      'x-signature': signBody(await webhookSecret(), timestamp, body),
    },
    body,
    signal: AbortSignal.timeout(20_000), // the API scales to zero, allow for a cold start
  });
  // 4xx (e.g. the inspection was deleted meanwhile) is final; 5xx makes Lambda retry the event.
  if (res.status >= 500) throw new Error(`API responded ${res.status}`);
  console.log('reported', result.key, res.status);
}

async function processRecord(record) {
  const Bucket = record.s3.bucket.name;
  const Key = decodeURIComponent(record.s3.object.key.replace(/\+/g, ' '));
  const declaredSize = record.s3.object.size;

  const reject = async (reason) => {
    console.warn('rejecting', Key, reason);
    await s3.send(new DeleteObjectCommand({ Bucket, Key }));
    await report({ key: Key, valid: false, reason });
  };

  if (declaredSize > MAX_BYTES) return reject('file larger than 5 MB');
  const obj = await s3.send(new GetObjectCommand({ Bucket, Key }));
  const data = Buffer.from(await obj.Body.transformToByteArray());
  const image = parseImage(data);
  if (!image) return reject('not a JPEG or PNG image');

  await report({
    key: Key,
    valid: true,
    size: data.length,
    width: image.width,
    height: image.height,
    sha256: createHash('sha256').update(data).digest('hex'),
  });
}

export async function handler(event) {
  for (const record of event.Records ?? []) await processRecord(record);
}

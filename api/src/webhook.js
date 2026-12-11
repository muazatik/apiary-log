import { createHmac, timingSafeEqual } from 'node:crypto';

// Signature scheme shared with the AWS Lambda: HMAC-SHA256(secret, `${timestamp}.${body}`)
export function sign(secret, timestamp, body) {
  return 'sha256=' + createHmac('sha256', secret).update(`${timestamp}.${body}`).digest('hex');
}

export function verify(secret, { timestamp, signature, body }, now = Date.now(), maxSkewMs = 5 * 60 * 1000) {
  if (!secret || !timestamp || !signature) return false;
  const ts = Number(timestamp);
  if (!Number.isFinite(ts) || Math.abs(now - ts) > maxSkewMs) return false;
  const expected = Buffer.from(sign(secret, timestamp, body));
  const given = Buffer.from(String(signature));
  return expected.length === given.length && timingSafeEqual(expected, given);
}

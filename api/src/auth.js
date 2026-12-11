import { createRemoteJWKSet, jwtVerify } from 'jose';

export const REQUIRED_SCOPE = 'access_as_user';

/** Validates Microsoft Entra ID v2 access tokens issued for this API. */
export function entraVerifier({ tenantId, clientId }) {
  const jwks = createRemoteJWKSet(
    new URL(`https://login.microsoftonline.com/${tenantId}/discovery/v2.0/keys`),
  );
  const issuer = `https://login.microsoftonline.com/${tenantId}/v2.0`;
  return async function verifyToken(token) {
    const { payload } = await jwtVerify(token, jwks, {
      issuer,
      audience: [clientId, `api://${clientId}`],
    });
    const scopes = String(payload.scp ?? '').split(' ');
    if (!scopes.includes(REQUIRED_SCOPE)) throw new Error('missing scope');
    if (!payload.oid) throw new Error('missing oid');
    return { id: payload.oid, name: payload.name ?? payload.preferred_username ?? 'user' };
  };
}

export function requireAuth(verifyToken) {
  return async (req, res, next) => {
    const header = req.get('authorization') ?? '';
    const match = /^Bearer (.+)$/i.exec(header);
    if (!match) return res.status(401).json({ error: 'missing bearer token' });
    try {
      req.user = await verifyToken(match[1]);
      next();
    } catch {
      res.status(401).json({ error: 'invalid token' });
    }
  };
}

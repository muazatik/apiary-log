import { S3Client, PutObjectCommand, GetObjectCommand } from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import { STSClient, AssumeRoleWithWebIdentityCommand } from '@aws-sdk/client-sts';
import { ManagedIdentityCredential } from '@azure/identity';

/**
 * Cross-cloud auth without long-lived keys: the container app's Azure managed identity gets an
 * Entra token for the "aws federation" app registration, which AWS STS exchanges for short-lived
 * credentials (IAM OIDC identity provider for the Entra tenant -> IAM role).
 */
export function awsCredentialsFromManagedIdentity({ region, roleArn, audience, managedIdentityClientId }) {
  const mi = new ManagedIdentityCredential({ clientId: managedIdentityClientId });
  // AssumeRoleWithWebIdentity is unsigned, so the placeholder credentials are never used.
  const sts = new STSClient({ region, credentials: { accessKeyId: 'unused', secretAccessKey: 'unused' } });
  let cached;
  return async () => {
    if (cached && cached.expiration.getTime() - Date.now() > 5 * 60 * 1000) return cached;
    const { token } = await mi.getToken(`${audience}/.default`);
    const out = await sts.send(
      new AssumeRoleWithWebIdentityCommand({
        RoleArn: roleArn,
        RoleSessionName: 'apiary-api',
        WebIdentityToken: token,
        DurationSeconds: 3600,
      }),
    );
    const c = out.Credentials;
    cached = {
      accessKeyId: c.AccessKeyId,
      secretAccessKey: c.SecretAccessKey,
      sessionToken: c.SessionToken,
      expiration: c.Expiration,
    };
    return cached;
  };
}

export const ALLOWED_TYPES = { 'image/jpeg': 'jpg', 'image/png': 'png' };
export const MAX_PHOTO_BYTES = 5 * 1024 * 1024;

export function s3Presigner({ bucket, region, credentials }) {
  const client = new S3Client({ region, credentials });
  return {
    putUrl: (key, contentType) =>
      getSignedUrl(client, new PutObjectCommand({ Bucket: bucket, Key: key, ContentType: contentType }), {
        expiresIn: 600,
        signableHeaders: new Set(['content-type']),
      }),
    getUrl: (key) => getSignedUrl(client, new GetObjectCommand({ Bucket: bucket, Key: key }), { expiresIn: 600 }),
  };
}

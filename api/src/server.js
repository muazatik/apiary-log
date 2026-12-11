import { createApp } from './app.js';
import { entraVerifier } from './auth.js';
import { cosmosStore } from './store.js';
import { awsCredentialsFromManagedIdentity, s3Presigner } from './s3.js';

const need = (name) => {
  const v = process.env[name];
  if (!v) throw new Error(`Missing environment variable ${name}`);
  return v;
};

const miClientId = need('AZURE_CLIENT_ID'); // client id of the container app's managed identity
const credentials = awsCredentialsFromManagedIdentity({
  region: need('AWS_REGION'),
  roleArn: need('AWS_ROLE_ARN'),
  audience: need('AWS_FEDERATION_AUDIENCE'),
  managedIdentityClientId: miClientId,
});

const app = createApp({
  verifyToken: entraVerifier({ tenantId: need('ENTRA_TENANT_ID'), clientId: need('ENTRA_CLIENT_ID') }),
  store: cosmosStore({ endpoint: need('COSMOS_ENDPOINT'), managedIdentityClientId: miClientId }),
  presigner: s3Presigner({ bucket: need('S3_BUCKET'), region: need('AWS_REGION'), credentials }),
  webhookSecret: need('WEBHOOK_SECRET'), // injected from Key Vault by Container Apps
  allowedOrigin: process.env.ALLOWED_ORIGIN,
});

const port = Number(process.env.PORT ?? 8080);
app.listen(port, () => console.log(`apiary api listening on ${port}`));

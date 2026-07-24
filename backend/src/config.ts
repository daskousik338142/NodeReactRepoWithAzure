import 'dotenv/config';

function required(name: string, fallback?: string): string {
  const v = process.env[name] ?? fallback;
  if (v === undefined || v === '') {
    throw new Error(`Missing required env var: ${name}`);
  }
  return v;
}

export const config = {
  port: Number(process.env.PORT ?? 8080),
  env: process.env.NODE_ENV ?? 'development',
  logLevel: process.env.LOG_LEVEL ?? 'info',
  corsOrigins: (process.env.CORS_ORIGINS ?? '').split(',').map(s => s.trim()).filter(Boolean),

  auth: {
    disabled: process.env.DISABLE_AUTH === 'true',
    issuer: process.env.OIDC_ISSUER ?? '',
    audience: process.env.OIDC_AUDIENCE ?? '',
    jwksUri: process.env.OIDC_JWKS_URI ?? '',
  },

  sql: {
    authType: (process.env.SQL_AUTH ?? 'SqlPassword') as 'SqlPassword' | 'AzureAD',
    server: required('SQL_SERVER'),
    database: required('SQL_DATABASE'),
    user: process.env.SQL_USER,
    password: process.env.SQL_PASSWORD,
    encrypt: (process.env.SQL_ENCRYPT ?? 'true') === 'true',
    trustServerCert: (process.env.SQL_TRUST_SERVER_CERT ?? 'false') === 'true',
  },

  storage: {
    account: required('STORAGE_ACCOUNT'),
    container: required('STORAGE_CONTAINER'),
    accountKey: process.env.STORAGE_ACCOUNT_KEY,
    // Optional override for emulators (Azurite): http://127.0.0.1:10000/devstoreaccount1
    endpointOverride: process.env.AZURITE_BLOB_ENDPOINT,
  },
} as const;

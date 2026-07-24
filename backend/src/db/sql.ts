import sql, { ConnectionPool, config as MssqlConfig } from 'mssql';
import { DefaultAzureCredential } from '@azure/identity';
import { config } from '../config';
import { logger } from '../logger';

let pool: ConnectionPool | null = null;
const credential = new DefaultAzureCredential();

async function buildConfig(): Promise<MssqlConfig> {
  const base: MssqlConfig = {
    server: config.sql.server,
    database: config.sql.database,
    options: {
      encrypt: config.sql.encrypt,
      trustServerCertificate: config.sql.trustServerCert,
      enableArithAbort: true,
    },
    pool: { min: 0, max: 10, idleTimeoutMillis: 30000 },
    connectionTimeout: 15000,
    requestTimeout: 30000,
  };

  if (config.sql.authType === 'AzureAD') {
    const token = await credential.getToken('https://database.windows.net/.default');
    if (!token) throw new Error('Failed to acquire Azure AD token for SQL');
    return {
      ...base,
      authentication: {
        type: 'azure-active-directory-access-token',
        options: { token: token.token },
      },
    };
  }

  return { ...base, user: config.sql.user, password: config.sql.password };
}

export async function getPool(): Promise<ConnectionPool> {
  if (pool && pool.connected) return pool;
  const cfg = await buildConfig();
  pool = await new sql.ConnectionPool(cfg).connect();
  pool.on('error', (err) => logger.error({ err }, 'SQL pool error'));
  logger.info({ server: config.sql.server, db: config.sql.database }, 'SQL pool connected');
  return pool;
}

export { sql };

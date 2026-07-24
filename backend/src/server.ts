import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import compression from 'compression';
import pinoHttp from 'pino-http';
import { config } from './config';
import { logger } from './logger';
import { compensationRouter } from './routes/compensation';
import { instructionsRouter } from './routes/instructions';
import { getPool } from './db/sql';
import { ensureContainer } from './storage/blob';

// Refuse to start with auth disabled in a non-dev environment.
if (config.auth.disabled && config.env !== 'development') {
  // eslint-disable-next-line no-console
  console.error('FATAL: DISABLE_AUTH=true is only allowed when NODE_ENV=development');
  process.exit(1);
}

const app = express();

app.use(helmet({ contentSecurityPolicy: false }));
app.use(compression());
app.use(express.json({ limit: '256kb' }));
app.use(
  cors({
    origin: (origin, cb) => {
      if (!origin) return cb(null, true); // curl, server-to-server
      cb(null, config.corsOrigins.includes(origin));
    },
    credentials: true,
    methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
  })
);
app.use(pinoHttp({ logger }));

app.get('/api/health', async (_req, res) => {
  res.json({ status: 'ok', ts: new Date().toISOString(), env: config.env });
});

app.get('/api/ready', async (_req, res) => {
  try {
    const pool = await getPool();
    await pool.request().query('SELECT 1 AS ok');
    res.json({ status: 'ready' });
  } catch (err) {
    logger.error({ err }, 'readiness check failed');
    res.status(503).json({ status: 'not_ready' });
  }
});

app.use('/api/compensation', compensationRouter);
app.use('/api/instructions', instructionsRouter);

// 404
app.use((_req, res) => res.status(404).json({ error: 'not_found' }));

// Error handler
app.use((err: unknown, _req: express.Request, res: express.Response, _next: express.NextFunction) => {
  logger.error({ err }, 'unhandled error');
  res.status(500).json({ error: 'internal_error' });
});

const server = app.listen(config.port, () => {
  logger.info({ port: config.port, env: config.env }, 'reports-backend listening');
});

// Best-effort blob container bootstrap — logs a warning if it fails (won't crash the API).
ensureContainer()
  .then(() => logger.info({ container: 'instructions' }, 'blob container ready'))
  .catch((err) => logger.warn({ err }, 'ensureContainer failed'));

// Graceful shutdown
function shutdown(signal: string) {
  logger.info({ signal }, 'shutting down');
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(1), 10_000).unref();
}
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));

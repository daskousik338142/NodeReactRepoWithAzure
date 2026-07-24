import { Request, Response, NextFunction } from 'express';
import jwt, { JwtHeader, SigningKeyCallback } from 'jsonwebtoken';
import jwksClient from 'jwks-rsa';
import { config } from '../config';

// Extend Express request with user
declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      user?: { sub: string; email?: string; roles?: string[]; raw: jwt.JwtPayload };
    }
  }
}

const client = config.auth.jwksUri
  ? jwksClient({ jwksUri: config.auth.jwksUri, cache: true, cacheMaxAge: 10 * 60 * 1000, rateLimit: true })
  : null;

function getKey(header: JwtHeader, cb: SigningKeyCallback): void {
  if (!client || !header.kid) return cb(new Error('JWKS not configured'));
  client.getSigningKey(header.kid, (err, key) => {
    if (err || !key) return cb(err ?? new Error('signing key not found'));
    cb(null, key.getPublicKey());
  });
}

export function requireAuth(req: Request, res: Response, next: NextFunction): void {
  if (config.auth.disabled) {
    req.user = { sub: 'dev-user', raw: { sub: 'dev-user' } as jwt.JwtPayload };
    return next();
  }
  const header = req.header('authorization') ?? '';
  const [scheme, token] = header.split(' ');
  if (scheme?.toLowerCase() !== 'bearer' || !token) {
    res.status(401).json({ error: 'missing_bearer_token' });
    return;
  }
  jwt.verify(
    token,
    getKey,
    {
      audience: config.auth.audience,
      issuer: config.auth.issuer,
      algorithms: ['RS256'],
    },
    (err, decoded) => {
      if (err || !decoded || typeof decoded === 'string') {
        res.status(401).json({ error: 'invalid_token', detail: err?.message });
        return;
      }
      const payload = decoded as jwt.JwtPayload;
      req.user = {
        sub: String(payload.sub ?? ''),
        email: typeof payload.email === 'string' ? payload.email : undefined,
        roles: Array.isArray(payload.roles) ? payload.roles as string[] : undefined,
        raw: payload,
      };
      next();
    }
  );
}

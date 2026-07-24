import { Router } from 'express';
import { getContainer } from '../storage/blob';
import { requireAuth } from '../auth/jwt';
import { logger } from '../logger';

export const instructionsRouter = Router();

// GET /api/instructions  -> list of PDFs
instructionsRouter.get('/', requireAuth, async (_req, res) => {
  try {
    const container = getContainer();
    const items: { name: string; sizeBytes: number; lastModified?: Date }[] = [];
    for await (const blob of container.listBlobsFlat()) {
      if (!blob.name.toLowerCase().endsWith('.pdf')) continue;
      items.push({
        name: blob.name,
        sizeBytes: blob.properties.contentLength ?? 0,
        lastModified: blob.properties.lastModified,
      });
    }
    res.json({ items });
  } catch (err) {
    logger.error({ err }, 'instructions list failed');
    res.status(500).json({ error: 'internal_error' });
  }
});

// GET /api/instructions/:name -> stream PDF
instructionsRouter.get('/:name', requireAuth, async (req, res) => {
  // Prevent path traversal - only allow simple file names.
  const name = req.params.name;
  if (!/^[A-Za-z0-9._-]+\.pdf$/i.test(name)) {
    return res.status(400).json({ error: 'invalid_name' });
  }
  try {
    const blob = getContainer().getBlobClient(name);
    if (!(await blob.exists())) {
      return res.status(404).json({ error: 'not_found' });
    }
    const dl = await blob.download();
    res.setHeader('Content-Type', dl.contentType ?? 'application/pdf');
    res.setHeader('Content-Disposition', `inline; filename="${name}"`);
    if (dl.contentLength) res.setHeader('Content-Length', String(dl.contentLength));
    dl.readableStreamBody?.pipe(res);
  } catch (err) {
    logger.error({ err, name }, 'instructions download failed');
    res.status(500).json({ error: 'internal_error' });
  }
});

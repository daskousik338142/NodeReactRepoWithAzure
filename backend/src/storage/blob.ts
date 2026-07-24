import { BlobServiceClient, StorageSharedKeyCredential } from '@azure/storage-blob';
import { DefaultAzureCredential } from '@azure/identity';
import { config } from '../config';

let client: BlobServiceClient | null = null;

export function getBlobService(): BlobServiceClient {
  if (client) return client;
  const url = config.storage.endpointOverride
    ?? `https://${config.storage.account}.blob.core.windows.net`;
  if (config.storage.accountKey) {
    const cred = new StorageSharedKeyCredential(config.storage.account, config.storage.accountKey);
    client = new BlobServiceClient(url, cred);
  } else {
    client = new BlobServiceClient(url, new DefaultAzureCredential());
  }
  return client;
}

export function getContainer() {
  return getBlobService().getContainerClient(config.storage.container);
}

/** Ensure the container exists (safe to call on every startup). */
export async function ensureContainer(): Promise<void> {
  await getContainer().createIfNotExists();
}

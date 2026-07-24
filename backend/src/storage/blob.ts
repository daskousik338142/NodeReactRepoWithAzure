import { BlobServiceClient, StorageSharedKeyCredential } from '@azure/storage-blob';
import { DefaultAzureCredential } from '@azure/identity';
import { config } from '../config';

let client: BlobServiceClient | null = null;

export function getBlobService(): BlobServiceClient {
  if (client) return client;
  const url = `https://${config.storage.account}.blob.core.windows.net`;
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

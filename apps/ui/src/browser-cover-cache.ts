import { sha256 } from './browser-file-io';
import { CoverBudgetError, coverDecodeBytes } from './cover-decode-budget';

type VerifiedCover = { digest: string; bytes?: Uint8Array<ArrayBuffer> };
const pendingVersions = new Map<string, Promise<VerifiedCover>>();

export function verifyCoverFile(snapshot: string, file: File, raw: boolean): Promise<VerifiedCover> {
  const existing = pendingVersions.get(snapshot);
  if (existing) return existing;
  const read = async (): Promise<VerifiedCover> => {
    if (2 * file.size >= coverDecodeBytes) throw new CoverBudgetError(raw ? 'RAW 输入超过封面预算。' : 'JPEG 输入超过预览预算。');
    if (file.size > 20 * 1024 * 1024) {
      const pieces: string[] = [];
      for (let start = 0; start < file.size; start += 8 * 1024 * 1024) {
        pieces.push(await sha256(new Uint8Array(await file.slice(start, start + 8 * 1024 * 1024).arrayBuffer())));
      }
      return { digest: await sha256(new TextEncoder().encode(pieces.join(''))) };
    }
    const bytes = new Uint8Array(await file.arrayBuffer());
    return { digest: await sha256(bytes), bytes };
  };
  const work = read().finally(() => pendingVersions.delete(snapshot));
  pendingVersions.set(snapshot, work);
  return work;
}

// Thumbnails are disposable and isolated from the database containing drafts and folder permissions.
const byteLimit = 96 * 1024 * 1024;
let database: Promise<IDBDatabase> | undefined;

function openCache() {
  database ??= new Promise<IDBDatabase>((resolve, reject) => {
    const request = indexedDB.open('memocard-cover-thumbnails', 1);
    request.onupgradeneeded = () => {
      const entries = request.result.createObjectStore('images', { keyPath: ['created', 'bytes', 'key'] });
      entries.createIndex('key', 'key', { unique: true });
    };
    request.onerror = () => reject(request.error);
    request.onsuccess = () => {
      const db = request.result;
      db.onversionchange = () => { db.close(); database = undefined; };
      resolve(db);
    };
  }).catch(error => { database = undefined; throw error; });
  return database;
}

type CachedImage = { key: string; blob: Blob; originalWidth?: number; previewOnly?: boolean };

export async function readCoverBlob(keys: string[]): Promise<CachedImage | undefined> {
  try {
    const db = await openCache();
    const index = db.transaction('images').objectStore('images').index('key');
    const entries = await Promise.all(keys.map(key => new Promise<CachedImage | undefined>((resolve, reject) => {
      const request = index.get(key);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    })));
    return entries.find(entry => entry?.blob);
  } catch { return undefined; }
}

export async function writeCoverBlob(key: string, blob: Blob, originalWidth?: number, previewOnly?: boolean) {
  if (blob.size > byteLimit) return;
  try {
    const db = await openCache();
    await new Promise<void>((resolve, reject) => {
      const tx = db.transaction('images', 'readwrite');
      tx.oncomplete = () => resolve();
      tx.onabort = () => reject(tx.error);
      const entries = tx.objectStore('images');
      // The unique index also handles another tab committing the same immutable variant first.
      entries.add({ key, blob, originalWidth, previewOnly, created: Date.now(), bytes: blob.size });
      const keys = entries.getAllKeys();
      keys.onsuccess = () => {
        let bytes = 0;
        const newestFirst = keys.result.reverse() as [number, number, string][];
        for (const [index, entry] of newestFirst.entries()) {
          bytes += entry[1];
          if (bytes > byteLimit || index >= 512) entries.delete(entry);
        }
      };
    });
  } catch { /* A full or unavailable cache still allows the current image to display. */ }
}

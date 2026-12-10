import { CoverBudgetError, withCoverDecoder } from './cover-decode-budget';

// Process one RAW at a time so a grid of photos doesn't allocate several decoder heaps.
let pending = Promise.resolve();
const coverRenders = new Map<string, Promise<Blob>>();

export function dngPreview(file: File, version?: string): Promise<Blob> {
  const existing = version && coverRenders.get(version);
  if (existing) return existing;
  async function render() {
    const worker = new Worker(new URL('./dng-preview.worker.ts', import.meta.url), { type: 'module' });
    try {
      return await new Promise<Blob>((resolve, reject) => {
        worker.onmessage = ({ data }: MessageEvent<Blob | string>) => {
          if (data instanceof Blob) resolve(data);
          else reject(data === 'COVER_BUDGET' ? new CoverBudgetError('RAW 解码超过封面预算。') : new Error(data));
        };
        worker.onerror = event => reject(new Error(event.message));
        worker.postMessage({ file, cover: Boolean(version) });
      });
    } finally {
      worker.terminate();
    }
  }
  const next = pending.then(() => version ? withCoverDecoder(render) : render()).finally(() => {
    if (version) coverRenders.delete(version);
  });
  if (version) coverRenders.set(version, next);
  pending = next.then(() => {}, () => {});
  return next;
}

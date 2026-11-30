// Process one RAW at a time so a grid of photos doesn't allocate several decoder heaps.
let pending = Promise.resolve();

export function dngPreview(file: File): Promise<Blob> {
  const next = pending.then(async () => {
    const worker = new Worker(new URL('./dng-preview.worker.ts', import.meta.url), { type: 'module' });
    try {
      return await new Promise<Blob>((resolve, reject) => {
        worker.onmessage = ({ data }: MessageEvent<Blob | string>) => {
          if (data instanceof Blob) resolve(data);
          else reject(new Error(data));
        };
        worker.onerror = event => reject(new Error(event.message));
        worker.postMessage(file);
      });
    } finally {
      worker.terminate();
    }
  });
  pending = next.then(() => {}, () => {});
  return next;
}

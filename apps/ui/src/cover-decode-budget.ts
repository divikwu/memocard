// A miss may need the full source raster even when a decoder accepts resize hints.
export class CoverBudgetError extends Error {
  readonly code = 'PREVIEW_LIMIT';
}
export const coverDecodeBytes = 224 * 1024 * 1024;
export const maxOriginalCoverPixels = 4_000_000;
export type CoverSize = { width: number; height: number };

let pending = Promise.resolve();
export function withCoverDecoder<T>(run: () => Promise<T>): Promise<T> {
  const next = pending.then(run);
  pending = next.then(() => {}, () => {});
  return next;
}

export function coverBitmapSize(source: CoverSize, target: CoverSize, encodedBytes: number, sourceBytesPerPixel = 6): CoverSize {
  const pixels = source.width * source.height;
  const scale = Math.min(1, Math.max(target.width / source.width, target.height / source.height),
    Math.sqrt(8_000_000 / pixels), 16384 / Math.max(source.width, source.height));
  const width = Math.max(1, Math.floor(source.width * scale));
  const height = Math.max(1, Math.floor(source.height * scale));
  // Source and codec scratch, resized bitmap, output and current displayed surface.
  const bytes = encodedBytes + sourceBytesPerPixel * pixels + 4 * width * height + 8 * target.width * target.height;
  if (!(pixels > 0 && bytes <= coverDecodeBytes)) throw new CoverBudgetError('图片超过封面解码预算。');
  return { width, height };
}

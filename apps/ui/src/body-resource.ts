import { readBrowserAsset } from './browser-runtime';
import { imageGeometry, isAnimated } from './browser-cover-bitmap';
import { readCoverBlob, writeCoverBlob } from './browser-cover-cache';
import { coverDecodeBytes, withCoverDecoder } from './cover-decode-budget';
import { edges, rememberVariant, variants } from './image-variants';

export type ImageGeometry = { width: number; height: number };
export type ImageTarget = number | 'preview' | 'original';
const originalWidths = new WeakMap<Blob, number>();
const pending = new Map<string, Promise<Blob>>();

async function makeVariant(original: Blob, target: ImageTarget, source: ImageGeometry & { highDepth: boolean }) {
  const pixels = source.width * source.height;
  if (target === 'original') {
    // Allow for the previous displayed surface, the source raster and decoder scratch.
    if ((source.highDepth ? 16 : 8) * pixels + original.size + 32_000_000 > coverDecodeBytes ||
      Math.max(source.width, source.height) > 16384) throw new Error('原图超过查看器解码预算。');
    return original;
  }
  const available = (coverDecodeBytes - original.size - (source.highDepth ? 12 : 6) * pixels) / 12;
  if (!(available >= 1)) throw new Error('正文图片超过解码预算。');
  if (await isAnimated(original)) {
    if (24 * pixels + original.size <= coverDecodeBytes) return original;
    throw new Error('动图超过播放预算。');
  }
  const wanted = target === 'preview' ? 2560 / Math.max(source.width, source.height) : target / source.width;
  const scale = Math.min(1, wanted, Math.sqrt(Math.min(8_000_000, available) / pixels), 16384 / Math.max(source.width, source.height));
  if (scale === 1) return original;
  const width = Math.max(1, Math.floor(scale * source.width)), height = Math.max(1, Math.floor(scale * source.height));
  const bitmap = await createImageBitmap(original, { resizeWidth: width, resizeHeight: height, resizeQuality: 'high' });
  try {
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext('2d');
    if (!context) throw new Error('图片画布不可用。');
    context.drawImage(bitmap, 0, 0, width, height);
    const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, original.type === 'image/jpeg' ? 'image/jpeg' : original.type === 'image/png' ? 'image/png' : 'image/webp', 0.88));
    if (!blob) throw new Error('图片编码失败。');
    return blob;
  } finally { bitmap.close(); }
}

export async function readBodyResource(path: string, binding: string, target: ImageTarget,
  verify: (version: string) => void, reserve?: (geometry: ImageGeometry) => void) {
  let originalWidth: number | undefined;
  let key = '', cached: Blob | undefined, delivered = target;
  const original = await readBrowserAsset(path, binding, async version => {
    verify(version);
    const prefix = version + '/body-v1/';
    key = prefix + target;
    if (target === 'original') return;
    const keys = typeof target === 'number' ? edges.filter(width => width >= target).map(width => prefix + width) : [key];
    const memory = keys.find(k => variants.has(k));
    const memoryBlob = memory && variants.get(memory);
    const hit = memory && memoryBlob ? { key: memory, blob: memoryBlob, originalWidth: originalWidths.get(memoryBlob) } : await readCoverBlob(keys);
    if (hit) {
      cached = hit.blob;
      originalWidth = hit.originalWidth;
      if (originalWidth) originalWidths.set(cached, originalWidth);
      if (typeof target === 'number') delivered = Number(hit.key.slice(prefix.length));
    }
    return cached;
  });
  const geometry = await imageGeometry(original);
  reserve?.(geometry);
  if (cached) {
    rememberVariant(key.replace(/[^/]+$/, String(delivered)), cached);
    return { blob: cached, delivered, originalWidth };
  }
  let work = pending.get(key);
  if (!work) {
    work = withCoverDecoder(async () => {
      const blob = variants.get(key) ?? await makeVariant(original, target, geometry);
      if (target !== 'original') {
        rememberVariant(key, blob);
        originalWidths.set(blob, geometry.width);
        await writeCoverBlob(key, blob, geometry.width);
      }
      return blob;
    }).finally(() => pending.delete(key));
    pending.set(key, work);
  }
  return { blob: await work, delivered, originalWidth: geometry.width };
}

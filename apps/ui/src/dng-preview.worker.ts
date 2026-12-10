import { CoverBudgetError, coverDecodeBytes } from './cover-decode-budget';
import { initWLibraw, type WLibRawFile } from '@wasmedia/wlibraw';

async function jpegPreview(image: ImageBitmap | OffscreenCanvas): Promise<Blob> {
  const scale = Math.min(1, 2560 / Math.max(image.width, image.height));
  const width = Math.max(1, Math.round(image.width * scale));
  const height = Math.max(1, Math.round(image.height * scale));
  const canvas = new OffscreenCanvas(width, height);
  const context = canvas.getContext('2d')!;
  context.drawImage(image, 0, 0, width, height);
  return canvas.convertToBlob({ type: 'image/jpeg', quality: 0.88 });
}

async function embeddedImage(raw: WLibRawFile): Promise<ImageBitmap | null> {
  try {
    const thumb = raw.thumbnail();
    return await createImageBitmap(new Blob([new Uint8Array(thumb.data)], { type: thumb.mime }), { imageOrientation: 'from-image' });
  } catch {
    return null;
  }
}

async function render(file: File, cover: boolean): Promise<Blob> {
  const inputBytes = 2 * file.size;
  if (cover && inputBytes >= coverDecodeBytes) throw new CoverBudgetError('RAW 输入超过封面预算。');
  const decoder = await initWLibraw();
  const raw = decoder.open(await file.arrayBuffer());
  try {
    if (!raw.metadata.dngVersion) throw new Error('附件不是 DNG 图片。');
    const { thumbnail, rawWidth, rawHeight } = raw.metadata;
    const embeddedBytes = thumbnail.width * thumbnail.height * 12 + thumbnail.length;
    const embedded = !cover || (thumbnail.width > 0 && thumbnail.height > 0 && inputBytes + embeddedBytes <= coverDecodeBytes)
      ? await embeddedImage(raw) : null;
    if (embedded) {
      try { return await jpegPreview(embedded); }
      finally { embedded.close(); }
    }
    // LibRaw applies camera orientation when processing the sensor pixels.
    if (cover && (!(rawWidth > 0 && rawHeight > 0) || inputBytes + rawWidth * rawHeight * 12 > coverDecodeBytes)) {
      throw new CoverBudgetError('RAW 解码超过封面预算。');
    }
    const decoded = raw.decode({ halfSize: true, useCameraWb: true });
    try {
      const { data, width, height } = decoded.toImageData();
      const canvas = new OffscreenCanvas(width, height);
      canvas.getContext('2d')!.putImageData(new ImageData(new Uint8ClampedArray(data), width, height), 0, 0);
      return await jpegPreview(canvas);
    } finally { decoded.free(); }
  } finally { raw.close(); }
}

self.onmessage = async ({ data }: MessageEvent<{ file: File; cover: boolean }>) => {
  try { self.postMessage(await render(data.file, data.cover)); }
  catch (error) { self.postMessage(error instanceof CoverBudgetError ? 'COVER_BUDGET' : '无法生成这张 DNG 原片的预览。'); }
};

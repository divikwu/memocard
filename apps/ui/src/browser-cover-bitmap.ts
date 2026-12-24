import { imageSize } from 'image-size';
import { CoverBudgetError, coverBitmapSize, maxOriginalCoverPixels, type CoverSize } from './cover-decode-budget';

export async function isAnimated(blob: Blob) {
  if (blob.type === 'image/gif') return true;
  if (blob.type === 'image/webp') {
    const header = new Uint8Array(await blob.slice(0, 21).arrayBuffer());
    return String.fromCharCode(...header.slice(12, 16)) === 'VP8X' && (header[20] & 2) !== 0;
  }
  if (blob.type === 'image/png') {
    // APNG requires acTL before its first IDAT. Skip chunk payloads (e.g. ICC profiles).
    for (let offset = 8; offset + 8 <= blob.size;) {
      const header = await blob.slice(offset, offset + 8).arrayBuffer();
      const type = new DataView(header).getUint32(4);
      if (type === 0x6163544c) return true; // acTL
      if (type === 0x49444154) break; // IDAT
      offset += 12 + new DataView(header).getUint32(0);
    }
  }
  return false;
}

// A JPEG can have multiple APP segments before its frame header.
export async function encodedImageSize(original: Blob, header: Uint8Array) {
  try { return imageSize(header); }
  catch (error) {
    if (header.length === original.size) throw error;
    // An existing JPEG may exceed the import limit. Never copy an unbounded
    // file into JS memory just to inspect a missing or malformed frame header.
    return imageSize(new Uint8Array(await original.slice(0, 20 * 1024 * 1024).arrayBuffer()));
  }
}

export async function imageGeometry(original: Blob) {
  const header = new Uint8Array(await original.slice(0, 256 * 1024).arrayBuffer());
  const info = await encodedImageSize(original, header);
  const source = (info.orientation ?? 1) >= 5 ? { width: info.height, height: info.width } : info;
  const highDepth = (original.type === 'image/png' && header[24] === 16) || original.type === 'image/heic';
  return { width: source.width, height: source.height, highDepth, rotated: (info.orientation ?? 1) >= 5 };
}

export async function readCoverBitmap(original: Blob, target: CoverSize) {
  const source = await imageGeometry(original);
  let resize: CoverSize;
  try { resize = coverBitmapSize(source, target, original.size, source.highDepth ? 12 : 6); }
  catch (error) {
    if (!(error instanceof CoverBudgetError) || original.type !== 'image/jpeg') throw error;
    const { scaledJPEG } = await import('./scaled-jpeg');
    resize = coverBitmapSize(source, target, original.size, 0);
    return { source, bitmap: await scaledJPEG(original, source, resize) };
  }
  const canShowOriginal = original.size <= 20 * 1024 * 1024 && source.width * source.height <= maxOriginalCoverPixels;
  if (typeof createImageBitmap !== 'function' || await isAnimated(original)) {
    if (canShowOriginal) return;
    throw new CoverBudgetError('原图超过卡片显示预算。');
  }
  try {
    const bitmap = await createImageBitmap(original, { resizeWidth: resize.width, resizeHeight: resize.height, resizeQuality: 'high' });
    return { source, bitmap };
  } catch (error) {
    if (canShowOriginal) return;
    throw error;
  }
}

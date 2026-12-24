import { CoverBudgetError, coverDecodeBytes, type CoverSize } from './cover-decode-budget';

// A resize hint on createImageBitmap may still allocate the full raster. Check the
// decoder itself with a small JPEG before handing it a high-resolution stream.
let supported: Promise<boolean> | undefined;
async function probeScaling() {
  if (typeof ImageDecoder !== 'function') return false;
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 64;
  const sample = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, 'image/jpeg'));
  if (!sample) return false;
  const decoder = new ImageDecoder({ type: sample.type, data: sample.stream(), desiredWidth: 16, desiredHeight: 16 });
  try {
    const { image } = await decoder.decode();
    try { return image.codedWidth === 16 && image.codedHeight === 16; }
    finally { image.close(); }
  } finally { decoder.close(); }
}

// Skip APP/COM payloads, including embedded thumbnails. Progressive JPEG decoders
// can keep coefficients for the entire source even when returning a scaled frame.
export function baselineJPEG(header: Uint8Array) {
  if (header[0] !== 0xff || header[1] !== 0xd8) return false;
  let offset = 2;
  while (offset + 5 < header.length && header[offset] === 0xff) {
    while (header[offset] === 0xff) offset++;
    const marker = header[offset++];
    const length = header[offset] * 256 + header[offset + 1];
    if (length < 2 || offset + length > header.length) return false;
    if (marker === 0xc0) return length >= 11 && header[offset + 2] === 8;
    if (marker !== 0xdb && marker !== 0xc4 && marker !== 0xdd && marker !== 0xfe && (marker < 0xe0 || marker > 0xef)) return false;
    offset += length;
  }
  return false;
}

export async function scaledJPEG(file: Blob, source: CoverSize & { rotated: boolean }, output: CoverSize) {
  const blocked = new CoverBudgetError('JPEG 超过预览预算。');
  if (!baselineJPEG(new Uint8Array(await file.slice(0, 256 * 1024).arrayBuffer()))) throw blocked;
  const w = source.rotated ? source.height : source.width;
  const h = source.rotated ? source.width : source.height;
  // JPEG decoders use integral eighths. Round up for sharpness, then step down
  // until input, intermediate pixels, output canvas and scratch space fit.
  const available = coverDecodeBytes - 2 * file.size - 8 * output.width * output.height - 16 * 1024 * 1024;
  const maxPixels = Math.min(8_000_000, available / 8);
  let steps = Math.min(8, Math.ceil(8 * Math.max(output.width / source.width, output.height / source.height)));
  while (steps && Math.ceil(w * steps / 8) * Math.ceil(h * steps / 8) > maxPixels) steps--;
  if (!steps || !await (supported ??= probeScaling().catch(() => false))) throw blocked;
  const decoder = new ImageDecoder({ type: 'image/jpeg', data: file.stream(),
    desiredWidth: Math.ceil(w * steps / 8), desiredHeight: Math.ceil(h * steps / 8) });
  try {
    const { image } = await decoder.decode();
    try {
      if (image.codedWidth * image.codedHeight > maxPixels) throw blocked;
      return await createImageBitmap(image, { resizeWidth: output.width, resizeHeight: output.height, resizeQuality: 'high' });
    } finally { image.close(); }
  } finally { decoder.close(); }
}

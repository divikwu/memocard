import type { PhotoInfo } from '@memocard/contracts';
import { cameraDate, validOffset } from './photo-date';
import { sha256, type BrowserDirectoryHandle } from './browser-file-io';

// Matches PhotoSupplement.digest. Bound each WebCrypto input even for large RAW files.
async function digest(file: File) {
  const size = 8 * 1024 * 1024;
  const pieces = [];
  for (let start = 0; start < file.size; start += size) {
    pieces.push(await sha256(new Uint8Array(await file.slice(start, start + size).arrayBuffer())));
  }
  return pieces.length === 1 ? pieces[0] : sha256(new TextEncoder().encode(pieces.join('')));
}

function text(value: unknown): value is string {
  return typeof value === 'string' && value.length <= 256 && value.trim().length > 0 && !/\p{Cc}/u.test(value);
}

// A vault may be edited outside MemoCard. Only fill capture fields, never replace
// attachment facts or propagate an arbitrary metadata dictionary into the viewer.
export function supplementFields(info: PhotoInfo, fields: Record<string, unknown>) {
  const result = { ...info };
  for (const key of ['make', 'model', 'lens', 'place'] as const) {
    if (text(fields[key])) result[key] ??= fields[key];
  }
  if (text(fields.originalFilename) && !/[/\\]/.test(fields.originalFilename)) result.originalFilename ??= fields.originalFilename;
  if (!cameraDate(info.capturedAt) && text(fields.capturedAt) && cameraDate(fields.capturedAt)) {
    result.capturedAt = fields.capturedAt;
  }
  if (cameraDate(result.capturedAt) && (fields.capturedAt == null || result.capturedAt === fields.capturedAt) &&
      !validOffset(info.offset) && text(fields.offset) && validOffset(fields.offset)) {
    result.offset = fields.offset;
  }
  for (const key of ['focalLength', 'equivalent', 'aperture', 'iso', 'seconds', 'compensation'] as const) {
    const n = fields[key];
    if (typeof n === 'number' && Number.isFinite(n) && (n > 0 || key === 'compensation')) result[key] ??= n;
  }
  const { latitude, longitude } = fields;
  if (info.latitude == null && info.longitude == null && typeof latitude === 'number' && typeof longitude === 'number' &&
      Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180) {
    result.latitude = latitude;
    result.longitude = longitude;
  }
  return result;
}

export async function supplementedPhoto(root: BrowserDirectoryHandle, path: string, file: File, info: PhotoInfo): Promise<PhotoInfo> {
  const unavailable = { ...info, supplementUnavailable: true };
  try {
    const directory = await root.getDirectoryHandle('.memocard');
    const name = 'photo-info-' + await sha256(new TextEncoder().encode(path.normalize('NFC'))) + '.json';
    let record: File;
    try {
      record = await (await directory.getFileHandle(name)).getFile();
    } catch (error) {
      if (!(error instanceof Error && error.name === 'NotFoundError')) throw error;
      await directory.getFileHandle('.' + name + '.icloud');
      return unavailable;
    }
    if (record.size > 32768) return unavailable;
    const bytes = new Uint8Array(await record.arrayBuffer());
    const saved = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
    if (saved?.version !== 1 || !saved.fields || typeof saved.fields !== 'object' || Array.isArray(saved.fields) ||
        typeof saved.digest !== 'string' || saved.digest !== await digest(file)) return unavailable;
    return { ...supplementFields(info, saved.fields), supplementHash: await sha256(bytes) };
  } catch (error) {
    return error instanceof Error && error.name === 'NotFoundError' ? info : unavailable;
  }
}

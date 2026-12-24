import { readFileSync } from 'node:fs';
import { expect, it, vi } from 'vitest';
import { readCoverBitmap } from './browser-cover-bitmap';
import { readImageFile } from './browser-image-type';

it('coalesces verification for concurrent body and cover misses and streams a later miss from the File', async () => {
  const header = Uint8Array.from([255, 216, 255, 224, 1, 2, 3, 4]);
  const file = new File([header], 'photo.jpg', {lastModified: 42});
  const reads = vi.spyOn(file, 'arrayBuffer');
  const versions = new Map<string, string>();
  const seen = new Set<string>();
  const miss = async (version: string) => { seen.add(version); return undefined; };
  const load = (source: File, table = versions) => readImageFile(source, 'photo.jpg', 'binding', 'vault', table, () => {}, miss);
  const pair = await Promise.all([load(file), load(file)]);
  expect(reads).toHaveBeenCalledTimes(1);
  expect(seen.size).toBe(1);
  expect(pair.map(blob => blob.type)).toEqual(['image/jpeg', 'image/jpeg']);
  const late = await load(file);
  expect(new Uint8Array(await late.arrayBuffer())).toEqual(header);
  expect(reads).toHaveBeenCalledTimes(1);
  const changed = new Uint8Array(header); changed[7] = 5;
  await load(new File([changed], file.name, {lastModified: file.lastModified}), new Map());
  expect(seen.size).toBe(2);
});

it('rejects RAW covers that cannot fit the decoder before reading the file', async () => {
  const file = new File([], 'oversized.dng');
  Object.defineProperty(file, 'size', { value: 112 * 1024 * 1024 });
  const slice = vi.spyOn(file, 'slice').mockImplementation(() => { throw new Error('unexpected file read'); });
  await expect(readImageFile(file, file.name, 'binding', 'vault', new Map(), () => {}, async () => undefined))
    .rejects.toThrow('RAW 输入超过封面预算');
  expect(slice).not.toHaveBeenCalled();
});

it('streams oversized existing JPEGs only to version-checked preview consumers', async () => {
  const file = new File([Uint8Array.of(255, 216, 255, 224, 0, 16), new Uint8Array(20 * 1024 * 1024)], 'large.jpg');
  const wholeFile = vi.spyOn(file, 'arrayBuffer');
  const read = (source: File, preview = true) => readImageFile(source, source.name, 'binding', 'vault',
    new Map(), () => {}, preview ? async () => undefined : undefined);
  await expect(read(file, false)).rejects.toMatchObject({ code: 'INVALID_ATTACHMENT' });
  await expect(read(new File([file.slice(5)], 'fake.jpg'))).rejects.toMatchObject({ code: 'INVALID_ATTACHMENT' });
  await expect(read(file)).resolves.toMatchObject({ type: 'image/jpeg', size: file.size });
  expect(wholeFile).not.toHaveBeenCalled();
});

it('keeps oversized JPEGs out of the original cover fallback when decoding is unavailable or fails', async () => {
  const bytes = readFileSync(new URL('../../../tests/fixtures/images/info.jpg', import.meta.url));
  const small = new Blob([bytes], { type: 'image/jpeg' });
  const large = new Blob([small, new Uint8Array(20 * 1024 * 1024)], { type: small.type });
  const target = { width: 320, height: 180 };
  try {
    vi.stubGlobal('createImageBitmap', undefined);
    await expect(readCoverBitmap(small, target)).resolves.toBeUndefined();
    await expect(readCoverBitmap(large, target)).rejects.toMatchObject({ code: 'PREVIEW_LIMIT' });
    vi.stubGlobal('createImageBitmap', vi.fn().mockRejectedValue(new Error('decode failed')));
    await expect(readCoverBitmap(small, target)).resolves.toBeUndefined();
    await expect(readCoverBitmap(large, target)).rejects.toThrow('decode failed');
  } finally { vi.unstubAllGlobals(); }
});

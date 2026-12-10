import { expect, it, vi } from 'vitest';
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

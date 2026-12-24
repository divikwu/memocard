import { expect, it } from 'vitest';
import { baselineJPEG } from './scaled-jpeg';

it('only permits baseline 8-bit frames and skips JPEG markers inside EXIF thumbnails', () => {
  const header = [255, 216, 255, 225, 0, 6, 255, 192, 0, 11, 255];
  const frame = [192, 0, 11, 8, 40, 0, 32, 0, 1, 1, 17, 0];
  const check = (bytes: number[]) => baselineJPEG(Uint8Array.from(header.concat(bytes)));
  expect(check(frame)).toBe(true);
  expect(check([194, ...frame.slice(1)])).toBe(false);
  expect(check([192, 0, 11, 12, ...frame.slice(4)])).toBe(false);
  expect(check(frame.slice(0, 6))).toBe(false);
  expect(check([219, 0, 0, 255, ...frame])).toBe(false);
});

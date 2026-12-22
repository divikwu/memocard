import { describe, expect, it } from 'vitest';
import { photoRows } from './photo-info';

describe('photo info cards', () => {
  it('uses the camera clock, portrait size, zero EV and effective focal length', () => {
    expect(photoRows({ live: true, capturedAt: '2026:12:12 15:44:11', offset: '+08:00',
      width: 4284, height: 5712, byteCount: 3500000, pairedByteCount: 2200000, make: 'Apple',
      model: 'iPhone 16 Pro', lens: '主相机', equivalent: 24, aperture: 1.78, compensation: 0, iso: 800, seconds: 1 / 58,
    })).toMatchObject({ date: '2026年12月12日 星期六 15:44', camera: 'Apple iPhone 16 Pro',
      lens: '主相机 — 24 mm ƒ1.78', exposure: ['ISO 800', '24 mm', '0 ev', 'ƒ1.78', '1/58 s'],
      file: '24 MP · 4284 × 5712 · 静态 3.5 MB', paired: '配对 MOV 2.2 MB' });
  });
  it('keeps a missing lens distinct from exposure and never synthesizes a focal length', () => {
    expect(photoRows({ live: false, make: 'RICOH IMAGING COMPANY, LTD.', model: 'RICOH GR IIIx HDF', seconds: 2.5,
      focalLength: 26.1, compensation: -1 / 3, width: 4000, height: 6000, byteCount: 11000000,
    })).toMatchObject({ camera: 'RICOH GR IIIx HDF', exposure: ['-0.3 ev', '2.5 s'], lens: '无镜头信息',
      file: '24 MP · 4000 × 6000 · 11 MB' });
  });
  it('distinguishes absent tags and invalid dates from errors', () => {
    const empty = photoRows({ live: false, capturedAt: '0000:00:00 00:00:00', width: 1, height: 1 });
    expect(empty.date).toBeUndefined();
    expect(empty.message).toContain('没有可读取的拍摄信息');
    expect(empty.file).toBe('1 × 1');
    expect(photoRows({ live: false, issue: 'unreadable' }).message).toContain('无法读取');
  });
});

it('takes DNG dimensions from the main SubIFD and ignores the embedded preview', async () => {
  const { dngCrop } = await import('./dng-file');
  const bytes = new ArrayBuffer(64);
  const view = new DataView(bytes);
  view.setUint16(0, 0x4949);
  view.setUint16(8, 2, true);
  view.setUint16(10, 254, true);
  view.setUint16(12, 4, true);
  view.setUint32(14, 1, true);
  view.setUint16(22, 50720, true);
  view.setUint16(24, 3, true);
  view.setUint32(26, 2, true);
  view.setUint16(30, 6000, true);
  view.setUint16(32, 4000, true);
  expect(await dngCrop(new Blob([bytes]), new Uint32Array([8]))).toEqual([6000, 4000]);
  view.setUint32(18, 1, true);
  expect(await dngCrop(new Blob([bytes]), [8, 0xffffffff])).toBeUndefined();
});

import { describe, expect, it } from 'vitest';
import { supplementFields } from './browser-photo-supplement';
import { photoPlace } from './photo-place';
import { photoRows } from './photo-info';

describe('photo info cards', () => {
  it('uses the camera clock, portrait size, zero EV and effective focal length', () => {
    expect(photoRows({ live: true, capturedAt: '2026:12:12 15:44:11', offset: '+08:00',
      width: 4284, height: 5712, byteCount: 3500000, pairedByteCount: 2200000, make: 'Apple',
      model: 'iPhone 16 Pro', lens: '主相机', equivalent: 24, aperture: 1.78, compensation: 0, iso: 800, seconds: 1 / 58,
    })).toMatchObject({ date: '2026年12月12日 星期六 15:44', camera: 'Apple iPhone 16 Pro',
      lens: '主相机 — 24 mm ƒ1.78', exposure: ['ISO 800', '24 mm', '0 ev', 'ƒ1.78', '1/58 s'],
      file: '24 MP · 4284 × 5712', still: '静态照片 3.5 MB', paired: 'MOV 视频 2.2 MB' });
  });
  it('shortens known iPhone camera names without losing the EXIF string or inferring a lens from the zoom', () => {
    const lens = 'iPhone 16 Pro back triple camera 15.66mm f/2.8';
    expect(photoRows({ live: true, lens, equivalent: 120, aperture: 2.8, focalLength: 15.66,
      width: 3024, height: 4032, byteCount: 1300000, pairedByteCount: 3900000,
    })).toMatchObject({ lens: '后置三摄 · 等效 120 mm · ƒ2.8', originalLens: lens,
      file: '12 MP · 3024 × 4032', still: '静态照片 1.3 MB', paired: 'MOV 视频 3.9 MB' });
    expect(photoRows({ live: false, lens })).toMatchObject({ lens: '后置三摄', originalLens: lens });
    const other = 'Example 120mm f/2.8';
    expect(photoRows({ live: false, lens: other })).toMatchObject({ lens: other, originalLens: undefined });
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

it('supplements only missing capture fields and keeps GPS pairs and date offsets together', () => {
  const info = { live: false, capturedAt: '2026:12:12 15:44:11', filename: '旧图', iso: 250, compensation: 0 };
  expect(supplementFields(info, {
    live: true, format: 'DNG', width: 4000, filename: 'other', iso: 800, compensation: -0.3,
    capturedAt: '2026:12:13 09:11:11', offset: '+08:00', originalFilename: '../IMG.HEIC',
    seconds: -5, latitude: 1, longitude: 192, make: 'Apple', model: 'iPhone 16 Pro', lens: 'x'.repeat(257),
  })).toEqual({ ...info, make: 'Apple', model: 'iPhone 16 Pro' });
  expect(supplementFields(info, { offset: '+08:00' })).toEqual({ ...info, offset: '+08:00' });
  const fields = { capturedAt: info.capturedAt, offset: '+08:00', latitude: 0, longitude: 0, originalFilename: 'IMG.HEIC' };
  expect(supplementFields(info, fields)).toEqual({ ...info, ...fields });
});

it('ignores blank camera and place names in old photo supplements', () => {
  const info = { live: false, latitude: 1, longitude: 2 };
  expect(supplementFields(info, { model: '  ', place: ' ' })).toEqual(info);
});

it('repairs invalid EXIF dates without accepting impossible supplement dates or offsets', () => {
  const fields = { capturedAt: '2024:02:29 09:11:11', offset: '+08:00' };
  expect(supplementFields({ live: false, capturedAt: '0000:00:00 00:00:00', offset: '+25:55' }, fields))
    .toEqual({ live: false, ...fields });
  expect(supplementFields({ live: false }, { capturedAt: '2025:02:29 09:11:11', offset: '+08:00' })).toEqual({ live: false });
  expect(supplementFields({ live: false }, { capturedAt: fields.capturedAt, offset: '+25:55' }))
    .toEqual({ live: false, capturedAt: fields.capturedAt });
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

it('formats original city and sublocation without guessing or cutting proper names', () => {
  expect(photoPlace('杭州', '西湖')).toBe('杭州 · 西湖');
  expect(photoPlace('Columbus', 'Near East Side')).toBe('Near East Side, Columbus');
  expect(photoPlace('Oakland', 'Bay Area')).toBe('Bay Area, Oakland');
  expect(photoPlace('Paris', 'PARIS')).toBe('PARIS');
  expect(photoPlace('上海')).toBe('上海');
  expect(photoPlace(undefined, '一带一路公园')).toBe('一带一路公园');
  expect(photoPlace()).toBeUndefined();
});

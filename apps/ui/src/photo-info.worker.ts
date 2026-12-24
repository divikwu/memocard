import type { PhotoInfo } from '@memocard/contracts';
import { encodedImageSize } from './browser-cover-bitmap';
import { cameraDate, validOffset } from './photo-date';
import { photoPlace } from './photo-place';
import { parse } from 'exifr';
import { imageType } from './image-signature';
import { dngCrop, isDngFile } from './dng-file';

type Input = { file: File; live: boolean; pairedByteCount?: number };
function text(value: unknown) {
  if (typeof value === 'string' && value.trim() && value.length <= 256) return value.trim();
}
function number(value: unknown, signed = false) {
  if (typeof value === 'number' && Number.isFinite(value) && (signed || value > 0)) return value;
}

// WebP stores EXIF in a RIFF chunk. Skip the compressed pixels without reading them.
async function webpExif(file: Blob) {
  for (let offset = 12, n = 0; offset + 8 <= file.size && n < 1024; n++) {
    const chunk = new DataView(await file.slice(offset, offset + 8).arrayBuffer());
    const size = chunk.getUint32(4, true);
    if (offset + 8 + size > file.size) throw new Error('Invalid WebP');
    if (chunk.getUint32(0) === 0x45584946) {
      const data = file.slice(offset + 8, offset + 8 + Math.min(size, 4 * 1024 * 1024));
      const header = new Uint8Array(await data.slice(0, 6).arrayBuffer());
      return String.fromCharCode(...header) === 'Exif\0\0' ? data.slice(6) : data;
    }
    offset += 8 + size + (size % 2);
  }
}

async function read(file: File, info: PhotoInfo) {
  const head = new Uint8Array(await file.slice(0, 256 * 1024).arrayBuffer());
  const raw = /\.dng$/i.test(file.name) && await isDngFile(file);
  const ext = raw ? 'dng' : imageType(head)?.extension;
  if (!ext) { info.issue = 'unreadable'; return; }
  info.format = ext === 'jpg' ? 'JPEG' : ext === 'heic' ? 'HEIF' : ext.toUpperCase();
  let geometry;
  if (!raw) {
    // Match the viewer's file budget even for an existing, oversized attachment.
    try { geometry = await encodedImageSize(file.slice(0, 20 * 1024 * 1024), head); }
    catch { info.issue = 'unreadable'; }
  }
  // TIFF offsets are untrusted. Bound the metadata window even for very large RAW files.
  const source = ext === 'gif' ? undefined : ext === 'webp' ? await webpExif(file) : raw ? file.slice(0, 4 * 1024 * 1024) : file;
  const tags = !source ? {} : await parse(source, {
    translateValues: false, reviveValues: false, iptc: true,
    pick: ['Make', 'Model', 'LensModel', 'ISO', 'DateTimeOriginal', 'OffsetTimeOriginal', 'FNumber',
      'ExposureCompensation', 'FocalLengthIn35mmFormat', 'FocalLength', 'ExposureTime', 'Orientation',
      'GPSLatitude', 'GPSLatitudeRef', 'GPSLongitude', 'GPSLongitudeRef', 'Sublocation', 'City',
      'DefaultCropSize', 'ImageWidth', 'ImageHeight', 'SubfileType', 'SubIFD', 'ExifImageWidth', 'ExifImageHeight'],
  }) ?? {};
  const crop = raw ? (!tags.SubfileType && tags.DefaultCropSize) || await dngCrop(file, tags.SubIFD) : undefined;
  const w = raw ? crop?.[0] : geometry?.width ?? tags.ExifImageWidth;
  const h = raw ? crop?.[1] : geometry?.height ?? tags.ExifImageHeight;
  if (number(w) && number(h) && w <= 1e6 && h <= 1e6) {
    const rotated = [5, 6, 7, 8].includes(geometry?.orientation ?? tags.Orientation);
    info.width = Math.round(rotated ? h : w);
    info.height = Math.round(rotated ? w : h);
  }
  info.make = text(tags.Make);
  info.model = text(tags.Model);
  info.lens = text(tags.LensModel);
  const time = text(tags.DateTimeOriginal), offset = text(tags.OffsetTimeOriginal);
  if (cameraDate(time)) info.capturedAt = time;
  if (validOffset(offset)) info.offset = offset;
  info.iso = number(tags.ISO);
  info.seconds = number(tags.ExposureTime);
  info.aperture = number(tags.FNumber);
  info.compensation = number(tags.ExposureCompensation, true);
  info.focalLength = number(tags.FocalLength);
  info.equivalent = number(tags.FocalLengthIn35mmFormat);
  info.place = photoPlace(text(tags.City), text(tags.Sublocation));
  const lat = number(tags.latitude, true), lon = number(tags.longitude, true);
  if (lat !== undefined && lon !== undefined && Math.abs(lat) <= 90 && Math.abs(lon) <= 180 &&
      ['N', 'S'].includes(tags.GPSLatitudeRef) && ['E', 'W'].includes(tags.GPSLongitudeRef)) {
    info.latitude = lat;
    info.longitude = lon;
  }
}

self.onmessage = async ({ data: { file, live, pairedByteCount } }: MessageEvent<Input>) => {
  const name = file.name.replace(/\.[^.]+$/, '');
  const info: PhotoInfo = { byteCount: file.size, live, pairedByteCount };
  if (!live && !/^[a-f\d]{8}(-[a-f\d]{4}){3}-[a-f\d]{12}$/i.test(name)) info.filename = name;
  try { await read(file, info); }
  catch { info.issue = 'unreadable'; }
  self.postMessage(info);
};

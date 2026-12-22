import type { PhotoInfo } from '@memocard/contracts';
import { request } from './bridge';
import type { ResolvedLink } from './vault-links';

const pending = new Map<string, Promise<PhotoInfo>>();

export function loadPhotoInfo(source: string, vaultBinding?: string, version?: string | number) {
  const key = JSON.stringify([vaultBinding, source, version]);
  const existing = pending.get(key);
  if (existing) return existing;
  const read = requestPhoto(source, vaultBinding).finally(() => pending.delete(key));
  pending.set(key, read);
  return read;
}

async function requestPhoto(source: string, vaultBinding?: string): Promise<PhotoInfo> {
  if (!vaultBinding) throw Object.assign(new Error('请重新打开照片。'), { code: 'UNAUTHORIZED' });
  let path: string;
  if (source.startsWith('memocard-resolve:')) {
    const { target, sourcePath, wiki } = JSON.parse(decodeURIComponent(source.slice('memocard-resolve:'.length)));
    const link = await request<ResolvedLink>('resolveLink', { target, sourcePath, wiki, vaultBinding });
    if (link.kind !== 'image') throw Object.assign(new Error('找不到照片。'), { code: 'FILE_MISSING' });
    path = link.path;
  } else {
    const prefix = ['/api/assets/', 'memocard-asset://vault/'].find(value => source.startsWith(value));
    if (!prefix) throw Object.assign(new Error('请打开库中的照片。'), { code: 'PATH_NOT_ALLOWED' });
    path = source.slice(prefix.length).split('/').map(decodeURIComponent).join('/');
  }
  return request<PhotoInfo>('getPhotoInfo', { path, vaultBinding });
}

export function photoError(error: unknown) {
  switch ((error as {code?: string})?.code) {
    case 'FILE_PENDING': return '原片尚未下载，请在下载完成后重试。';
    case 'FILE_NOT_FOUND': case 'FILE_MISSING': case 'LINK_NOT_FOUND': return '找不到这张照片，文件可能已移动。';
    case 'VAULT_CHANGED': case 'WEB_UNAUTHORIZED': case 'UNAUTHORIZED': return '笔记库授权已变化，请重新打开照片。';
    case 'NO_PERMISSION': case 'PATH_NOT_ALLOWED': case 'SYMLINK_NOT_ALLOWED': return '没有权限读取这张照片。';
    default: return '无法读取照片信息，请重试。';
  }
}

function cameraTime(value?: string) {
  if (!value || !/^\d{4}:\d\d:\d\d \d\d:\d\d:\d\d$/.test(value)) return;
  const iso = value.slice(0, 10).replaceAll(':', '-') + 'T' + value.slice(11);
  const date = new Date(iso + 'Z');
  if (!Number.isFinite(+date) || !date.toISOString().startsWith(iso)) return;
  return new Intl.DateTimeFormat('zh-CN', {
    timeZone: 'UTC', year: 'numeric', month: 'long', day: 'numeric', weekday: 'long', hour: '2-digit', minute: '2-digit',
  }).format(date).replace('日星期', '日 星期');
}

function size(bytes: number) {
  const unit = bytes >= 1e6 ? 1e6 : bytes >= 1000 ? 1000 : 1;
  return Number((bytes / unit).toFixed(1)) + (unit === 1 ? ' B' : unit === 1000 ? ' KB' : ' MB');
}

export function photoRows(info: PhotoInfo) {
  const { model, make, equivalent, aperture, seconds, compensation, width, height, byteCount, live } = info;
  const camera = make && model?.toLowerCase().startsWith(make.toLowerCase().split(' ')[0]) ? model : [make, model].filter(Boolean).join(' ');
  const date = cameraTime(info.capturedAt);
  const mm = equivalent && equivalent + ' mm';
  const stop = aperture && 'ƒ' + Number(aperture.toFixed(2));
  const shutter = seconds && (seconds <= 0.5 && Math.abs(Math.round(1 / seconds) * seconds - 1) < 0.02
    ? '1/' + Math.round(1 / seconds) : Number(seconds.toPrecision(4))) + ' s';
  const exposure = [info.iso && 'ISO ' + info.iso, mm, compensation !== undefined && Number(compensation.toFixed(1)) + ' ev', stop, shutter].filter(Boolean);
  const lens = info.lens ? [info.lens, [mm, stop].filter(Boolean).join(' ')].filter(Boolean).join(' — ')
    : camera || exposure.length || info.focalLength ? '无镜头信息' : undefined;
  const mp = width && height ? width * height / 1e6 : 0;
  const file = [mp >= 0.01 && Number(mp.toFixed(mp < 1 ? 2 : 0)) + ' MP',
    width && height && width + ' × ' + height, byteCount !== undefined && (live ? '静态 ' : '') + size(byteCount)].filter(Boolean).join(' · ');
  const paired = info.pairedByteCount !== undefined && '配对 MOV ' + size(info.pairedByteCount);
  const message = info.issue ? info.issue === 'unsupported' ? '暂不支持读取此原片的拍摄信息。' : '原片信息不完整，部分内容无法读取。'
    : !date && !lens && !info.place && info.latitude === undefined ? '这张照片没有可读取的拍摄信息。' : undefined;
  return { camera, date, exposure, lens, file, paired, message };
}

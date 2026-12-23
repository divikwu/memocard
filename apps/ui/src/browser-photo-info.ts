import { supplementedPhoto } from './browser-photo-supplement';
import { imageScope } from './browser-image-type';
import type { PhotoInfo } from '@memocard/contracts';
import { BrowserVaultError, type BrowserDirectoryHandle } from './browser-file-io';

export async function browserPhotoInfo(root: BrowserDirectoryHandle, path: string, compatible: boolean) {
  imageScope(path, compatible);
  const components = path.split('/');
  const filename = components.pop()!;
  let directory = root;
  for (const component of components) directory = await directory.getDirectoryHandle(component);
  const live = path.endsWith('.livephoto/cover.jpg');
  async function resource(name: string) {
    try {
      return await (await directory.getFileHandle(name)).getFile();
    } catch (error) {
      if (!(error instanceof Error && error.name === 'NotFoundError')) throw error;
      // Check the provider marker by name only. Never read a hidden file or fall back to a derived cover.
      try { await directory.getFileHandle('.' + name + '.icloud'); }
      catch (cause) {
        if (cause instanceof Error && cause.name === 'NotFoundError') return;
        throw cause;
      }
      throw new BrowserVaultError('FILE_PENDING', '原片尚未下载。', true);
    }
  }
  const original = live ? await resource('original.heic') ?? await resource('original.heif') : undefined;
  const file = original ?? await resource(filename);
  if (!file) throw new BrowserVaultError('FILE_MISSING', '找不到这张照片。', true);
  const video = live ? await resource('paired.mov').catch(() => undefined) : undefined;
  const worker = new Worker(new URL('./photo-info.worker.ts', import.meta.url), { type: 'module' });
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    const info = await new Promise<PhotoInfo>((resolve, reject) => {
      const fail = () => reject(new BrowserVaultError('IO_ERROR', '无法读取照片信息。', true));
      timer = setTimeout(fail, 15000);
      worker.onerror = fail;
      worker.onmessage = ({ data }: MessageEvent<PhotoInfo>) => resolve(data);
      worker.postMessage({ file, live, pairedByteCount: video?.size });
    });
    return supplementedPhoto(root, path, file, info);
  } finally {
    clearTimeout(timer);
    worker.terminate();
  }
}

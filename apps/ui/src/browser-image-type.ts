import { BrowserVaultError, fileAt, safeParts, type BrowserDirectoryHandle } from "./browser-file-io";
import { imageType } from "./image-signature";

export function imageScope(path: string, compatible: boolean, allowMotion = false) {
  const scope = compatible ? 'vault' : 'assets';
  const allowed = /\.(png|jpe?g|webp|gif|heic|heif|dng)$/i.test(path) || (allowMotion && path.endsWith('.livephoto/motion.mp4'));
  if (!allowed || safeParts(path, scope).some(part => part.startsWith('.'))) {
    throw new BrowserVaultError('PATH_NOT_ALLOWED', '只允许读取笔记库中的图片或实况照片附件。');
  }
  return scope;
}

export async function readDisplayAsset(root: BrowserDirectoryHandle, compatible: boolean, path: string, binding: string, scope: string,
  versions: Map<string, string>, checkBinding: () => void, onCoverVersion?: (version: string) => Promise<Blob | undefined>) {
  const file = await (await fileAt(root, path, imageScope(path, compatible, true))).getFile();
  if (path.endsWith('.livephoto/motion.mp4')) {
    checkBinding();
    return file.slice(0, file.size, 'video/mp4');
  }
  return readImageFile(file, path, binding, scope, versions, checkBinding, onCoverVersion);
}

export async function readImageFile(file: File, path: string, binding: string, scope: string,
  versions: Map<string, string>, checkBinding: () => void, onCoverVersion?: (version: string) => Promise<Blob | undefined>): Promise<Blob> {
  const raw = /\.dng$/i.test(path);
  if (!raw && file.size > 20 * 1024 * 1024) {
    // Only the bounded preview pipeline may consume these files. Keep uploads
    // and unscaled attachment reads on their existing size limit.
    if (!onCoverVersion || imageType(new Uint8Array(await file.slice(0, 32).arrayBuffer()))?.extension !== 'jpg') {
      throw new BrowserVaultError("INVALID_ATTACHMENT", "图片超过 20 MB。");
    }
  }
  let bytes: Uint8Array<ArrayBuffer> | undefined;
  let version: string | undefined;
  if (onCoverVersion) {
    const snapshot = JSON.stringify([binding, path, file.lastModified, file.size]);
    version = versions.get(snapshot);
    if (!version) {
      // Verify content once per page, including replacements preserving both length and timestamp.
      const { verifyCoverFile } = await import('./browser-cover-cache');
      const verified = await verifyCoverFile(snapshot, file, raw);
      bytes = verified.bytes;
      version = JSON.stringify([scope, path, verified.digest]);
      versions.set(snapshot, version);
      if (versions.size > 256) versions.delete(versions.keys().next().value!);
    }
    checkBinding();
    const cached = await onCoverVersion(version);
    checkBinding();
    if (cached) return cached;
  }
  if (raw) {
    const { dngPreview } = await import('./dng-preview');
    const preview = await dngPreview(file, version);
    checkBinding();
    return preview;
  }
  // A previously verified snapshot can go straight from its File-backed Blob to the decoder.
  // Only sniff its signature here. A concurrent edit invalidates the File snapshot.
  const header = bytes ?? new Uint8Array(await file.slice(0, 32).arrayBuffer());
  const type = imageType(header);
  if (!type) throw new BrowserVaultError("INVALID_ATTACHMENT", "附件不是支持的图片。");
  checkBinding();
  return bytes ? new Blob([bytes], { type: type.mime }) : file.slice(0, file.size, type.mime);
}

async function verifyDecodedImage(blob: Blob) {
  const image = await createImageBitmap(blob);
  const valid = image.width > 0 && image.height > 0;
  image.close();
  if (!valid) throw new Error("empty image");
}

export async function readImageAttachment(name: string, params: Record<string, unknown>, decodeImage = verifyDecodedImage) {
  if (params.file instanceof Blob && /\.dng$/i.test(name)) {
    const { isDngFile } = await import("./dng-file");
    if (!await isDngFile(params.file)) throw new BrowserVaultError("INVALID_ATTACHMENT", "无法识别这张 DNG 原片。");
    return { content: params.file, extension: "dng" };
  }
  let bytes: Uint8Array;
  try {
    const base64 = params.base64;
    if (typeof base64 !== "string" || base64.length > 28 * 1024 * 1024) throw new Error("too large");
    bytes = Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
  } catch { throw new BrowserVaultError("INVALID_ATTACHMENT", "图片内容无效或超过 20 MB。"); }
  if (!bytes.length || bytes.byteLength > 20 * 1024 * 1024) throw new BrowserVaultError("INVALID_ATTACHMENT", "图片不能为空或超过 20 MB。");
  const type = imageType(bytes);
  if (!type) throw new BrowserVaultError("INVALID_ATTACHMENT", "请选择有效的 PNG、JPEG、GIF、WebP、HEIC 或 HEIF 图片。");
  if (type.extension === "heic") throw new BrowserVaultError("UNSUPPORTED_ATTACHMENT", "此浏览器无法可靠读取 HEIC 或 HEIF 图片，请先转换为 PNG 或 JPEG。");
  try { await decodeImage(new Blob([bytes as Uint8Array<ArrayBuffer>], { type: type.mime })); }
  catch { throw new BrowserVaultError("INVALID_ATTACHMENT", "无法解码这张图片，请重新选择有效的 PNG、JPEG、GIF 或 WebP 图片。"); }
  return { content: bytes, extension: type.extension };
}

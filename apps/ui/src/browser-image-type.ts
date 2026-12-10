import { BrowserVaultError } from "./browser-file-io";

export function imageType(bytes: Uint8Array): { extension: string; mime: string } | null {
  const ascii = (start: number, end: number) => String.fromCharCode(...bytes.slice(start, end));
  if (bytes.length > 24 && bytes.slice(0, 8).every((b, i) => b === [137, 80, 78, 71, 13, 10, 26, 10][i]) && ascii(12, 16) === "IHDR") return { extension: "png", mime: "image/png" };
  if (bytes.length > 4 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return { extension: "jpg", mime: "image/jpeg" };
  if (bytes.length > 10 && ["GIF87a", "GIF89a"].includes(ascii(0, 6))) return { extension: "gif", mime: "image/gif" };
  if (bytes.length > 16 && ascii(0, 4) === "RIFF" && ascii(8, 12) === "WEBP") return { extension: "webp", mime: "image/webp" };
  if (bytes.length > 16 && ascii(4, 8) === "ftyp" && ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].includes(ascii(8, 12))) return { extension: "heic", mime: "image/heic" };
  return null;
}

export async function readImageFile(file: File, path: string, binding: string, scope: string,
  versions: Map<string, string>, checkBinding: () => void, onCoverVersion?: (version: string) => Promise<Blob | undefined>): Promise<Blob> {
  const raw = /\.dng$/i.test(path);
  if (!raw && file.size > 20 * 1024 * 1024) throw new BrowserVaultError("INVALID_ATTACHMENT", "图片超过 20 MB。");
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

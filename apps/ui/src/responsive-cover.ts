import { isBrowserVault, isLocalWeb } from './client-mode';
import { readBrowserAsset } from './browser-runtime';
import { CoverBudgetError, maxOriginalCoverPixels, withCoverDecoder } from './cover-decode-budget';
import { readCoverBlob, writeCoverBlob } from './browser-cover-cache';

import { edges, observeImageSize, variants, rememberVariant } from './image-variants';

type Geometry = { width: number; height: number };
const generating = new Map<string, Promise<Blob | undefined>>();
const browserCoverPreviews = new Map<string, Blob>();

function cacheCoverPreview(version: string, image: HTMLImageElement | ImageBitmap, width: number, height: number) {
  const side = Math.max(width, height);
  if (!side || browserCoverPreviews.has(version)) return;
  const scale = Math.min(1, 40 / side);
  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, Math.round(width * scale));
  canvas.height = Math.max(1, Math.round(height * scale));
  const context = canvas.getContext('2d');
  if (!context) return;
  context.drawImage(image, 0, 0, canvas.width, canvas.height);
  canvas.toBlob(blob => {
    if (!blob) return;
    void writeCoverBlob(version + '/preview', blob);
    browserCoverPreviews.set(version, blob);
    if (browserCoverPreviews.size > 128) browserCoverPreviews.delete(browserCoverPreviews.keys().next().value!);
  });
}

function slotTarget(slot: Geometry, edge: number): Geometry {
  const longest = Math.max(slot.width, slot.height);
  return {
    width: Math.max(1, Math.round(edge * slot.width / longest)),
    height: Math.max(1, Math.round(edge * slot.height / longest)),
  };
}

function browserSizes(image: HTMLImageElement) {
  const slot = image.getBoundingClientRect();
  if (!slot.width || !slot.height) return [];
  const pixels = Math.max(slot.width, slot.height) * (window.devicePixelRatio || 1);
  return edges.filter(edge => edge >= pixels || edge === edges[edges.length - 1]).map(edge => slotTarget(slot, edge));
}

function cropOutput(source: Geometry, target: Geometry) {
  const scale = Math.min(1, source.width / target.width, source.height / target.height);
  return { width: Math.max(1, Math.round(target.width * scale)), height: Math.max(1, Math.round(target.height * scale)) };
}

function keyForSize(size: Geometry) { return `${size.width}x${size.height}`; }

async function makeBrowserCover(version: string, original: Blob, target: Geometry): Promise<Blob | undefined> {
  const { readCoverBitmap } = await import('./browser-cover-bitmap');
  const decoded = await readCoverBitmap(original, target);
  if (!decoded) return;
  const { source, bitmap } = decoded;
  try {
    cacheCoverPreview(version, bitmap, bitmap.width, bitmap.height);
    const output = cropOutput(bitmap, target);
    const key = version + '/' + keyForSize(target);
    if (output.width === source.width && output.height === source.height && original.size <= 20 * 1024 * 1024) {
      rememberVariant(key, original);
      await writeCoverBlob(key, original);
      return original;
    }
    const scale = Math.min(bitmap.width / target.width, bitmap.height / target.height);
    const width = target.width * scale, height = target.height * scale;
    const canvas = document.createElement('canvas');
    canvas.width = output.width;
    canvas.height = output.height;
    const context = canvas.getContext('2d');
    if (!context) throw new Error('封面画布不可用。');
    context.drawImage(bitmap, (bitmap.width - width) / 2, (bitmap.height - height) / 2, width, height,
      0, 0, output.width, output.height);
    const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, 'image/webp', 0.84));
    if (!blob) throw new Error('无法编码封面。');
    rememberVariant(key, blob);
    await writeCoverBlob(key, blob);
    return blob;
  } finally { bitmap.close(); }
}

function bindBrowserCover(image: HTMLImageElement, preview: HTMLImageElement, path: string, binding: string,
  alive: () => boolean, enqueue: (run: () => Promise<void>) => () => void, onError: () => void) {
  let selectedSize: string | undefined;
  let originalOnly = false;
  let version: string | undefined;
  let objectURL: string | undefined;
  let previewURL: string | undefined;
  let cancel: (() => void) | undefined;
  let stopSizing: (() => void) | undefined;
  let reading = false;

  function cachePreview() {
    if (originalOnly && !previewURL && version && alive()) cacheCoverPreview(version, image, image.naturalWidth, image.naturalHeight);
  }
  function upgrade() {
    if (reading || !alive() || originalOnly) return;
    const sizes = browserSizes(image);
    if (!sizes.length || sizes.some(size => keyForSize(size) === selectedSize)) return;
    reading = true;
    cancel = enqueue(load);
  }
  async function load() {
    reading = true;
    const sizes = browserSizes(image);
    const target = sizes[0];
    if (!stopSizing) stopSizing = observeImageSize(image, upgrade);
    if (!target) { reading = false; return; }
    const size = keyForSize(target);
    let cached: Blob | undefined;
    let deliveredSize = size;
    let verified = false;
    let sizeChanged = false;
    try {
      const blob = await readBrowserAsset(path, binding, async nextVersion => {
        if (!alive()) return;
        if (version && version !== nextVersion) {
          image.removeAttribute('src');
          preview.removeAttribute('src');
          preview.removeAttribute('data-ready');
          if (objectURL) URL.revokeObjectURL(objectURL);
          if (previewURL) URL.revokeObjectURL(previewURL);
          objectURL = previewURL = selectedSize = undefined;
        }
        version = nextVersion;
        const candidates = sizes.map(size => nextVersion + '/' + keyForSize(size));
        const memoryKey = candidates.find(key => variants.has(key));
        const hit = memoryKey ? { key: memoryKey, blob: variants.get(memoryKey)! } : await readCoverBlob(candidates);
        if (!alive()) return;
        if (hit) {
          cached = hit.blob;
          deliveredSize = hit.key.slice(nextVersion.length + 1);
          rememberVariant(hit.key, hit.blob);
          return hit.blob;
        }
        if (!objectURL && !previewURL) {
          const tiny = browserCoverPreviews.get(nextVersion) ?? (await readCoverBlob([nextVersion + '/preview']))?.blob;
          if (tiny && alive()) {
            previewURL = URL.createObjectURL(tiny);
            preview.src = previewURL;
          }
        }
        return cached;
      });
      if (!alive()) return;
      verified = true;
      let cover = cached;
      if (!cover && !version) throw new Error('无法确认附件版本。');
      if (!cover && version) {
        const key = version + '/' + size;
        let work = generating.get(key);
        if (!work) {
          const currentVersion = version;
          work = withCoverDecoder(async () => variants.get(key) ?? await makeBrowserCover(currentVersion, blob, target)).finally(() => generating.delete(key));
          generating.set(key, work);
        }
        cover = await work;
      }
      if (!alive()) return;
      if (!browserSizes(image).some(size => keyForSize(size) === deliveredSize)) {
        sizeChanged = true;
        return;
      }
      const nextURL = URL.createObjectURL(cover ?? blob);
      if (objectURL) {
        const candidate = new Image();
        candidate.src = nextURL;
        try { await candidate.decode(); }
        catch (error) { URL.revokeObjectURL(nextURL); throw error; }
        if (!alive()) { URL.revokeObjectURL(nextURL); return; }
        URL.revokeObjectURL(objectURL);
      }
      selectedSize = deliveredSize;
      originalOnly = !cover;
      objectURL = nextURL;
      image.addEventListener('load', cachePreview, { once: true });
      image.src = objectURL;
    } catch (error) {
      if (alive() && (!objectURL || !verified)) {
        if (error instanceof CoverBudgetError) image.dataset.coverRetry = 'budget';
        onError();
      }
      return;
    } finally { reading = false; if (sizeChanged) upgrade(); }
    upgrade();
  }
  return { load, release() {
    cancel?.();
    stopSizing?.();
    image.removeEventListener('load', cachePreview);
    if (previewURL) URL.revokeObjectURL(previewURL);
    if (objectURL) URL.revokeObjectURL(objectURL);
  } };
}

function bindLocalCover(image: HTMLImageElement, preview: HTMLImageElement, path: string, onError: () => void) {
  const controller = new AbortController();
  let stopSizing: (() => void) | undefined;
  let canShowOriginal = false;
  let largeSource = false;
  let lastSharp: string | undefined;
  const rememberSharp = () => { lastSharp = image.currentSrc; };
  image.addEventListener('load', rememberSharp);
  const fallback = () => {
    stopSizing?.();
    image.removeAttribute('srcset');
    image.removeAttribute('sizes');
    if (lastSharp && image.currentSrc !== lastSharp) { image.src = lastSharp; return; }
    if (largeSource) image.dataset.coverRetry = 'budget';
    if (canShowOriginal) image.src = '/api/cover-images/original/' + path;
    else onError();
  };
  function onVariantError(event: Event) {
    if (!image.hasAttribute('srcset')) return;
    // Only report a failed card if its original also fails to load.
    event.stopImmediatePropagation();
    fallback();
  }
  image.addEventListener('error', onVariantError, true);
  void (async () => {
    try {
      const slot = image.getBoundingClientRect();
      const initial = slot.width && slot.height ? edges.map(edge => keyForSize(slotTarget(slot, edge))) : [];
      const headers = initial.length ? { 'X-MemoCard-Cover-Sizes': initial.join(',') } : undefined;
      const response = await fetch('/api/cover-images/dimensions/' + path, { signal: controller.signal, headers });
      if (!response.ok) throw new Error('Cover dimensions unavailable');
      const source: Geometry & { animated?: number; cachedMask?: number; skipPreview?: number } = await response.json();
      if (controller.signal.aborted) return;
      if (!(source.width > 0 && source.height > 0)) { fallback(); return; }
      canShowOriginal = source.width * source.height <= maxOriginalCoverPixels;
      largeSource = !canShowOriginal;
      if (source.animated) { fallback(); return; }
      let first = true;
      stopSizing = observeImageSize(image, () => {
        const slot = image.getBoundingClientRect();
        if (!slot.width || !slot.height) return;
        const candidates = new Map<number, string>();
        for (const edge of edges) {
          const target = slotTarget(slot, edge);
          const output = cropOutput(source, target);
          candidates.set(output.width, `/api/cover-images/${keyForSize(target)}/${path}`);
          if (target.width >= source.width || target.height >= source.height) break;
        }
        const entries = Array.from(candidates);
        const required = slot.width * (window.devicePixelRatio || 1);
        const preferred = entries.find(([width]) => width >= required) ?? entries[entries.length - 1];
        const hit = entries.find(([width, url]) => {
          const index = initial.indexOf(url.split('/')[3]);
          return width >= preferred[0] && index >= 0 && ((source.cachedMask ?? 0) & (1 << index)) !== 0;
        });
        if (first && !hit && !source.skipPreview && initial.length) preview.src = '/api/cover-previews/' + path;
        first = false;
        // Keep larger responsive candidates available for resizing and DPR changes.
        if (hit) for (const width of candidates.keys()) { if (width < hit[0]) candidates.delete(width); }
        const sizes = Math.ceil(slot.width) + 'px';
        const srcset = Array.from(candidates, ([width, candidate]) => `${candidate} ${width}w`).join(', ');
        if (image.sizes !== sizes) image.sizes = sizes;
        if (image.srcset !== srcset) image.srcset = srcset;
        const fallbackURL = candidates.values().next().value!;
        if (image.getAttribute('src') !== fallbackURL) image.src = fallbackURL;
      });
    } catch {
      if (!controller.signal.aborted) fallback();
    }
  })();
  return () => {
    controller.abort();
    image.removeEventListener('load', rememberSharp);
    stopSizing?.();
    image.removeEventListener('error', onVariantError, true);
    image.removeAttribute('src');
    image.removeAttribute('srcset');
    image.removeAttribute('sizes');
  };
}

export function bindResponsiveCover(image: HTMLImageElement, preview: HTMLImageElement, url: string, binding: string | null,
  alive: () => boolean, enqueue: (run: () => Promise<void>) => () => void, onError: () => void): { release(): void; load?(): Promise<void> } {
  if (isLocalWeb && url.startsWith('/api/assets/')) {
    const path = url.slice('/api/assets/'.length);
    return { release: bindLocalCover(image, preview, path, onError) };
  }
  if (isBrowserVault) {
    const prefix = 'memocard-asset://vault/';
    if (binding && url.startsWith(prefix)) {
      const path = url.slice(prefix.length).split('/').map(decodeURIComponent).join('/');
      return bindBrowserCover(image, preview, path, binding, alive, enqueue, onError);
    }
    onError();
  } else image.src = url;
  return { release() {} };
}

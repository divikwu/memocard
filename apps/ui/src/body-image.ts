import '../ui/business/note-image-failure.css';
import { edges, observeImageSize } from './image-variants';
import type { ImageGeometry as Geometry, ImageTarget } from './body-resource';
import { getBrowserVaultBinding } from './browser-runtime';
import { describeFailure, imageFailure, type ImageFailure } from './image-failure';

export { imageFailure } from './image-failure';

// Each mount owns the URL it displays. A viewer can hold the same URL across a body resize.
const references = new Map<string, number>();
function own(blob: Blob) {
  const url = URL.createObjectURL(blob);
  references.set(url, 1);
  return url;
}
export function retainImageURL(url: string) {
  const count = references.get(url);
  if (count) references.set(url, count + 1);
}
export function releaseImageURL(url: string) {
  const count = references.get(url);
  if (count === 1) { references.delete(url); URL.revokeObjectURL(url); }
  else if (count) references.set(url, count - 1);
}

type BodyAsset = {
  source: string; binding: string | null; originalWidth?: number; version?: string | number;
  widths: Map<string, number>; animated?: boolean; previewOnly?: boolean;
};
export const bodyAssets = new WeakMap<HTMLImageElement, BodyAsset>();

export class StaleBodyImage extends Error {}
export async function viewerResource(asset: BodyAsset, target: ImageTarget, signal: AbortSignal) {
  if (asset.binding) {
    const { readBodyResource } = await import('./body-resource');
    const path = asset.source.slice('memocard-asset://vault/'.length).split('/').map(decodeURIComponent).join('/');
    const result = await readBodyResource(path, asset.binding, target, version => {
      signal.throwIfAborted();
      if (getBrowserVaultBinding() !== asset.binding || version !== asset.version) throw new StaleBodyImage();
    });
    signal.throwIfAborted();
    if (getBrowserVaultBinding() !== asset.binding) throw new StaleBodyImage();
    asset.originalWidth ??= result.originalWidth;
    return own(result.blob);
  }
  const path = asset.source.slice('/api/assets/'.length);
  const selector = typeof target === 'number' ? 'body-' + target : 'viewer-' + target;
  return '/api/cover-images/' + selector + '/' + path + versionQuery(asset);
}

function versionQuery(asset: BodyAsset) {
  return typeof asset.version === 'number' ? '?v=' + asset.version : '';
}

export async function verifyViewerAsset(asset: Pick<BodyAsset, 'source' | 'binding' | 'version'>, signal: AbortSignal) {
  if (asset.binding) {
    const path = asset.source.slice('memocard-asset://vault/'.length).split('/').map(decodeURIComponent).join('/');
    const { readBrowserAsset } = await import('./browser-runtime');
    // Check permission and the file snapshot without fetching or decoding an unchanged original.
    await readBrowserAsset(path, asset.binding, async version => {
      signal.throwIfAborted();
      if (version !== asset.version) throw new StaleBodyImage();
      return new Blob();
    });
    return;
  }
  if (asset.version === undefined) return;
  const response = await fetch('/api/cover-images/viewer-version/' + asset.source.slice('/api/assets/'.length), {signal});
  if (!response.ok || (await response.json()) !== asset.version) throw new StaleBodyImage();
}

function reserve(image: HTMLImageElement, source: Geometry) {
  if (source.width > 0 && source.height > 0) image.style.aspectRatio = source.width + ' / ' + source.height;
}

function slotWidth(image: HTMLImageElement) {
  return Math.ceil(image.getBoundingClientRect().width || image.parentElement?.getBoundingClientRect().width || 0);
}

export function bindBodyImage(image: HTMLImageElement, url: string, binding: string | null, alive: () => boolean, onError: (failure: ImageFailure) => void) {
  const controller = new AbortController();
  let stop: (() => void) | undefined;
  let objectURL: string | undefined;
  const asset: BodyAsset = { source: url, binding, widths: new Map() };
  bodyAssets.set(image, asset);
  let selected = 0, reading = false;
  const targetWidth = () => edges.find(width => width >= slotWidth(image) * (window.devicePixelRatio || 1)) ?? edges[edges.length - 1];

  async function folder() {
    if (reading || !alive() || !slotWidth(image) || selected >= targetWidth()) return;
    const requested = targetWidth();
    const path = url.slice('memocard-asset://vault/'.length).split('/').map(decodeURIComponent).join('/');
    reading = true;
    let verified = false;
    try {
      const { readBodyResource } = await import('./body-resource');
      const result = await readBodyResource(path, binding!, requested, version => {
        if (!alive()) throw new DOMException('Disposed', 'AbortError');
        if (asset.version && asset.version !== version && objectURL) {
          image.removeAttribute('src');
          releaseImageURL(objectURL);
          objectURL = undefined;
          selected = 0;
          asset.originalWidth = undefined;
        }
        asset.version = version;
        verified = true;
      }, geometry => { if (alive()) reserve(image, geometry); });
      asset.originalWidth ??= result.originalWidth;
      asset.previewOnly = result.previewOnly;
      if (!alive()) return;
      const next = own(result.blob);
      if (objectURL) {
        const candidate = new Image();
        candidate.src = next;
        try { await candidate.decode(); }
        catch (error) { releaseImageURL(next); throw error; }
        if (!alive()) { releaseImageURL(next); return; }
        releaseImageURL(objectURL);
      }
      objectURL = next;
      image.src = next;
      selected = Number(result.delivered);
    } catch (error) {
      if (alive() && !verified && objectURL) {
        image.removeAttribute('src');
        releaseImageURL(objectURL);
        objectURL = undefined;
      }
      if (alive() && !objectURL) {
        // A layout change is not a recovery signal. Only a new binding starts another read.
        stop?.();
        onError(imageFailure('preview', error));
      }
      return;
    }
    finally { reading = false; }
    if (selected < targetWidth()) void folder();
  }

  async function load() {
    if (binding && url.startsWith('memocard-asset://vault/')) {
      // Await the first read inside the image scheduler. Later resizes share the serial decoder.
      const first = folder();
      stop = observeImageSize(image, () => { void folder(); });
      await first;
      return;
    }
    if (!url.startsWith('/api/assets/')) { onError(imageFailure('preview')); return; }
    const path = url.slice('/api/assets/'.length);
    const prefix = '/api/cover-images/';
    let response: Response;
    try { response = await fetch(prefix + 'body-info/' + path, { signal: controller.signal }); }
    catch {
      if (alive()) onError(describeFailure('dimensions', 'BRIDGE_UNAVAILABLE'));
      return;
    }
    if (!alive()) return;
    if (!response.ok) {
      // The service also returns 404 for unreadable or unsupported attachments.
      const code = response.status === 409 ? 'FILE_PENDING'
        : response.status === 401 || response.status === 403 ? 'WEB_UNAUTHORIZED' : `HTTP_${response.status}` as const;
      onError(describeFailure('dimensions', code));
      return;
    }
    const info: (Geometry & { animated?: number; maxWidth: number; previewOnly?: number; overBudget?: number; version?: number }) | null = await response.json().catch(() => null);
    if (!alive()) return;
    if (info?.overBudget) {
      reserve(image, info);
      onError(describeFailure('dimensions', 'PREVIEW_LIMIT'));
      return;
    }
    if (!info || !(info.maxWidth > 0)) { onError(describeFailure('dimensions', 'INVALID_RESPONSE')); return; }
    asset.originalWidth = info.width;
    asset.previewOnly = Boolean(info.previewOnly);
    asset.version = info.version;
    asset.animated = Boolean(info.animated);
    reserve(image, info);
    if (info.animated) {
      image.src = prefix + 'body-animation/' + path + versionQuery(asset);
      return;
    }
    const candidates = new Map<number, string>();
    for (const edge of edges) {
      candidates.set(Math.min(edge, info.maxWidth), prefix + 'body-' + edge + '/' + path + versionQuery(asset));
      if (edge >= info.maxWidth) break;
    }
    for (const [width, src] of candidates) asset.widths.set(new URL(src, document.baseURI).href, width);
    let lastSharp = '';
    image.addEventListener('load', () => { lastSharp = image.currentSrc; }, { signal: controller.signal });
    image.addEventListener('error', event => {
      stop?.();
      if (!lastSharp || !image.hasAttribute('srcset')) return;
      event.stopImmediatePropagation();
      image.removeAttribute('srcset');
      image.src = lastSharp;
    }, { capture: true, signal: controller.signal });
    const srcset = Array.from(candidates, ([width, src]) => src + ' ' + width + 'w').join(', ');
    stop = observeImageSize(image, () => {
      const width = slotWidth(image);
      if (!width) return;
      const sizes = width + 'px';
      if (image.sizes !== sizes) image.sizes = sizes;
      if (image.srcset !== srcset) image.srcset = srcset;
      if (!image.hasAttribute('src')) image.src = candidates.values().next().value!;
    });
  }
  return { load, release() {
    bodyAssets.delete(image);
    controller.abort();
    stop?.();
    image.removeAttribute('srcset');
    image.removeAttribute('sizes');
    image.removeAttribute('src');
    if (objectURL) releaseImageURL(objectURL);
  } };
}

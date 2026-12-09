import { request } from "./bridge";
import { resolvedImageURL, type ResolvedLink } from "./vault-links";
import { isBrowserVault, isLocalWeb } from "./client-mode";
import { getBrowserVaultBinding, readBrowserAsset } from "./browser-runtime";

const imageReads: { run: () => Promise<void>; isHighPriority: () => boolean }[] = [];
let activeReads = 0;
function queueImageRead(run: () => Promise<void>, isHighPriority: () => boolean) {
  const task = { run, isHighPriority };
  imageReads.push(task);
  function drain() {
    while (activeReads < 4 && imageReads.length) {
      const highPriorityIndex = imageReads.findIndex(read => read.isHighPriority());
      const [next] = imageReads.splice(Math.max(0, highPriorityIndex), 1);
      activeReads++;
      void next.run().finally(() => { activeReads--; drain(); });
    }
  }
  drain();
  return () => { const index = imageReads.indexOf(task); if (index !== -1) imageReads.splice(index, 1); };
}

const coverReadMargin = 240;
const browserCoverPreviews = new Map<string, Blob>();

function cacheCoverPreview(version: string, image: HTMLImageElement) {
  const side = Math.max(image.naturalWidth, image.naturalHeight);
  if (!side || browserCoverPreviews.has(version)) return;
  const scale = Math.min(1, 40 / side);
  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
  canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
  const context = canvas.getContext('2d');
  if (!context) return;
  context.drawImage(image, 0, 0, canvas.width, canvas.height);
  canvas.toBlob(blob => {
    if (!blob) return;
    browserCoverPreviews.set(version, blob);
    if (browserCoverPreviews.size > 128) browserCoverPreviews.delete(browserCoverPreviews.keys().next().value!);
  });
}

function whenVisible(image: HTMLImageElement, load: () => void, margin = 0): () => void {
  // The placeholder owns geometry before an image has a decoded size. A null
  // root also includes every ancestor clip, including fixed-height note cards.
  const target = image.closest<HTMLElement>('[data-image-state]') ?? image;
  if (typeof IntersectionObserver !== 'undefined' && (!margin || 'scrollMargin' in IntersectionObserver.prototype)) {
    const margins = margin ? { rootMargin: `${margin}px 0px`, scrollMargin: `${margin}px 0px` } : {};
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) { observer.disconnect(); load(); }
    }, { root: null, ...margins });
    observer.observe(target);
    return () => observer.disconnect();
  }
  let frame = 0, stopped = false;
  let observer: ResizeObserver | undefined;
  const ancestors: HTMLElement[] = [];
  for (let parent = target.parentElement; parent; parent = parent.parentElement) ancestors.push(parent);
  const stop = () => {
    stopped = true; cancelAnimationFrame(frame); observer?.disconnect();
    document.removeEventListener('scroll', schedule, true);
    document.removeEventListener('load', schedule, true);
    document.removeEventListener('toggle', schedule, true);
    window.removeEventListener('resize', schedule);
  };
  function check() {
    frame = 0;
    if (stopped || !target.isConnected) return;
    const rect = target.getBoundingClientRect();
    let left = Math.max(0, rect.left), top = Math.max(-margin, rect.top);
    let right = Math.min(window.innerWidth, rect.right), bottom = Math.min(window.innerHeight + margin, rect.bottom);
    for (const parent of ancestors) {
      const style = getComputedStyle(parent), bounds = parent.getBoundingClientRect();
      if (/hidden|clip|scroll|auto/.test(style.overflowX || style.overflow)) { left = Math.max(left, bounds.left); right = Math.min(right, bounds.right); }
      const overflowY = style.overflowY || style.overflow;
      if (/hidden|clip|scroll|auto/.test(overflowY)) {
        const padding = overflowY === 'clip' ? 0 : margin;
        top = Math.max(top, bounds.top - padding);
        bottom = Math.min(bottom, bounds.bottom + padding);
      }
    }
    if (right > left && bottom > top) { stop(); load(); }
  }
  function schedule() { if (!stopped && !frame) frame = requestAnimationFrame(check); }
  document.addEventListener('scroll', schedule, true);
  document.addEventListener('load', schedule, true);
  document.addEventListener('toggle', schedule, true);
  window.addEventListener('resize', schedule);
  if (typeof ResizeObserver !== 'undefined') {
    observer = new ResizeObserver(schedule);
    for (const element of [target, ...ancestors]) observer.observe(element);
  }
  check();
  return stop;
}

// Only URLs already validated by assetUrl reach this renderer. Blob URLs are never
// accepted from Markdown itself, and every renderer owns and revokes its own URL.
export function bindNoteImage(image: HTMLImageElement, source: string, onError?: () => void,
  { lazy = false, onResolved, coverPreview }: { lazy?: boolean | 'cover'; onResolved?: (url: string) => void; coverPreview?: HTMLImageElement | null } = {}
): () => void {
  let disposed = false, started = false;
  let visibleCover = false;
  let nearbyFrame = 0;
  let objectURL: string | undefined;
  let previewURL: string | undefined;
  let coverVersion: string | undefined;
  let cancelRead: (() => void) | undefined;
  const browser = isBrowserVault, resolving = source.startsWith('memocard-resolve:');
  const binding = browser ? getBrowserVaultBinding() : null;
  const alive = () => !disposed && (!browser || getBrowserVaultBinding() === binding);
  const cacheLoadedCover = () => {
    if (coverVersion && alive()) cacheCoverPreview(coverVersion, image);
  };
  const assignSource = (url: string) => {
    const prefix = '/api/assets/';
    if (coverPreview && isLocalWeb && url.startsWith(prefix)) {
      coverPreview.src = '/api/cover-previews/' + url.slice(prefix.length);
    }
    if (image.getAttribute('src') !== url) image.src = url;
  };
  function showCachedCover(version: string) {
    if (!alive() || !coverPreview) return;
    coverVersion = version;
    const preview = browserCoverPreviews.get(version);
    if (preview) {
      previewURL = URL.createObjectURL(preview);
      coverPreview.src = previewURL;
    }
  }
  async function read() {
    if (!alive()) return;
    try {
      let url = source;
      if (resolving) {
        const params = JSON.parse(decodeURIComponent(source.slice('memocard-resolve:'.length))) as Record<string, unknown>;
        const result = await request<ResolvedLink>('resolveLink', params);
        if (!alive()) return;
        if (result.kind !== 'image') { onError?.(); return; }
        url = resolvedImageURL(result.path);
      }
      onResolved?.(url);
      if (!browser) { assignSource(url); return; }
      const prefix = 'memocard-asset://vault/';
      if (!binding || !url.startsWith(prefix)) { onError?.(); return; }
      const path = url.slice(prefix.length).split('/').map(decodeURIComponent).join('/');
      const blob = coverPreview ? await readBrowserAsset(path, binding, showCachedCover) : await readBrowserAsset(path, binding);
      if (!alive()) return;
      objectURL = URL.createObjectURL(blob);
      if (coverVersion) image.addEventListener('load', cacheLoadedCover, { once: true });
      image.src = objectURL;
    } catch {
      if (alive()) {
        image.setAttribute('data-ui-tooltip', resolving ? '图片链接不存在或不唯一，请检查附件路径。' : '图片暂时无法读取，请检查文件夹授权和文件是否已下载。');
        onError?.();
      }
    }
  }
  const start = () => {
    if (started || !alive()) return;
    started = true;
    // Native/local Web URLs already use the browser's image loader; they do not
    // allocate a JS Blob and retain its existing loading/cache behavior.
    if (!browser && !resolving) { onResolved?.(source); assignSource(source); }
    else cancelRead = queueImageRead(read, () => visibleCover);
  };
  const stopVisible = lazy === 'cover' ? whenVisible(image, () => {
    if (!alive()) return;
    visibleCover = true;
    image.setAttribute('fetchpriority', 'high');
    coverPreview?.setAttribute('fetchpriority', 'high');
    start();
  }) : lazy && (browser || resolving) ? whenVisible(image, start) : undefined;
  const stopNearby = lazy === 'cover' ? whenVisible(image, () => {
    // Give viewport intersections from the same layout pass the first read slots.
    nearbyFrame = requestAnimationFrame(() => {
      if (visibleCover || !alive()) return;
      image.setAttribute('fetchpriority', 'low');
      coverPreview?.setAttribute('fetchpriority', 'low');
      start();
    });
  }, coverReadMargin) : undefined;
  if (!stopVisible) start();
  return () => {
    disposed = true;
    stopVisible?.();
    stopNearby?.();
    cancelAnimationFrame(nearbyFrame);
    cancelRead?.();
    image.removeEventListener('load', cacheLoadedCover);
    coverPreview?.removeAttribute('src');
    coverPreview?.removeAttribute('data-ready');
    if (previewURL) URL.revokeObjectURL(previewURL);
    if (objectURL) URL.revokeObjectURL(objectURL);
    if (browser) image.removeAttribute('src');
  };
}

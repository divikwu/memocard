import { request } from "./bridge";
import { resolvedImageURL, type ResolvedLink } from "./vault-links";
import { isBrowserVault } from "./client-mode";
import { getBrowserVaultBinding, readBrowserAsset } from "./browser-runtime";
import type { ImageFailure } from "./image-failure";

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
export function bindNoteImage(image: HTMLImageElement, source: string, onError?: (failure: ImageFailure) => void,
  { lazy = false, onResolved, cover }: { lazy?: boolean | 'cover' | 'body'; onResolved?: (url: string) => void;
    cover?: { preview: HTMLImageElement | null; bind: typeof import('./responsive-cover').bindResponsiveCover } } = {}
): () => void {
  let disposed = false, started = false;
  let visibleCover = false;
  let nearbyFrame = 0;
  let objectURL: string | undefined;
  const coverPreview = cover?.preview;
  let releaseCover: (() => void) | undefined;
  let cancelRead: (() => void) | undefined;
  const browser = isBrowserVault, resolving = source.startsWith('memocard-resolve:');
  const binding = browser ? getBrowserVaultBinding() : null;
  const alive = () => !disposed && (!browser || getBrowserVaultBinding() === binding);
  const assignSource = (url: string) => {
    if (image.getAttribute('src') !== url) image.src = url;
  };
  function reportFailure(failure: ImageFailure = { stage: 'preview', code: 'UNKNOWN' }) {
    if (!alive()) return;
    onError?.(failure);
  }
  const enqueue = (run: () => Promise<void>) => queueImageRead(run, () => visibleCover);
  async function read() {
    if (!alive()) return;
    let body: typeof import('./body-image') | undefined;
    let stage: ImageFailure['stage'] = 'preview';
    try {
      if (lazy === 'body') {
        body = await import('./body-image');
        if (!alive()) return;
      }
      let url = source;
      if (resolving) {
        stage = 'resolve';
        const params = JSON.parse(decodeURIComponent(source.slice('memocard-resolve:'.length))) as Record<string, unknown>;
        const result = await request<ResolvedLink>('resolveLink', params);
        if (!alive()) return;
        if (result.kind !== 'image') { reportFailure(body?.imageFailure('resolve')); return; }
        url = resolvedImageURL(result.path);
      }
      stage = 'preview';
      onResolved?.(url);
      if (body) {
        const renderer = body.bindBodyImage(image, url, binding, alive, reportFailure);
        releaseCover = renderer.release;
        await renderer.load();
        return;
      }
      if (cover && coverPreview) {
        const renderer = cover.bind(image, coverPreview, url, binding, alive, enqueue, reportFailure);
        releaseCover = renderer.release;
        await renderer.load?.();
        return;
      }
      if (!browser) { assignSource(url); return; }
      const prefix = 'memocard-asset://vault/';
      if (!binding || !url.startsWith(prefix)) { reportFailure(); return; }
      const path = url.slice(prefix.length).split('/').map(decodeURIComponent).join('/');
      const blob = await readBrowserAsset(path, binding);
      if (!alive()) return;
      objectURL = URL.createObjectURL(blob);
      image.src = objectURL;
    } catch (error) { reportFailure(body?.imageFailure(stage, error)); }
  }
  const start = () => {
    if (started || !alive()) return;
    started = true;
    // Native/local Web URLs already use the browser's image loader; they do not
    // allocate a JS Blob and retain its existing loading/cache behavior.
    if (!browser && !resolving && !coverPreview && lazy !== 'body') { onResolved?.(source); assignSource(source); }
    else cancelRead = enqueue(read);
  };
  const stopVisible = typeof lazy === 'string' ? whenVisible(image, () => {
    if (!alive()) return;
    visibleCover = true;
    image.setAttribute('fetchpriority', 'high');
    coverPreview?.setAttribute('fetchpriority', 'high');
    start();
  }) : lazy && (browser || resolving) ? whenVisible(image, start) : undefined;
  const stopNearby = typeof lazy === 'string' ? whenVisible(image, () => {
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
    releaseCover?.();
    coverPreview?.removeAttribute('src');
    coverPreview?.removeAttribute('data-ready');
    image.removeAttribute('data-cover-retry');
    if (lazy === 'body') image.style.removeProperty('aspect-ratio');
    if (objectURL) URL.revokeObjectURL(objectURL);
    if (browser) image.removeAttribute('src');
  };
}

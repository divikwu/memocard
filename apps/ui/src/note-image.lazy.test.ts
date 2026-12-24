// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { bindResponsiveCover } from './responsive-cover';
import { bindNoteImage } from './note-image';
import { request } from './bridge';
import { readBrowserAsset } from './browser-runtime';

const state = vi.hoisted(() => ({ binding: 'vault-a', browser: true, localWeb: false }));
vi.mock('./bridge', () => ({ request: vi.fn() }));
vi.mock('./client-mode', () => ({ get isLocalWeb() { return state.localWeb; }, get isBrowserVault() { return state.browser; } }));
vi.mock('./browser-runtime', () => ({ readBrowserAsset: vi.fn(), getBrowserVaultBinding: () => state.binding }));

const releases: (() => void)[] = [];
const pending: ((blob: Blob) => void)[] = [];
const observers: VisibilityObserver[] = [];
const intersection = (target: Element, isIntersecting: boolean): IntersectionObserverEntry => ({
  target, isIntersecting, time: 0, rootBounds: null, intersectionRatio: isIntersecting ? 1 : 0,
  boundingClientRect: target.getBoundingClientRect(), intersectionRect: target.getBoundingClientRect(),
});
class VisibilityObserver {
  target: Element | null = null;
  constructor(readonly callback: IntersectionObserverCallback, readonly options: IntersectionObserverInit) { observers.push(this); }
  observe(target: Element) { this.target = target; }
  disconnect() { this.target = null; }
  show(visible = true) { if (this.target) this.callback([intersection(this.target, visible)], this as unknown as IntersectionObserver); }
}
const settle = async () => { for (let index = 0; index < 8; index++) await Promise.resolve(); };
const image = (index: number, source = `memocard-asset://vault/assets/photo-${index}.png`) => {
  const target = document.createElement('img');
  target.loading = 'lazy';
  document.body.append(target);
  releases.push(bindNoteImage(target, source, undefined, { lazy: true }));
  return target;
};
beforeEach(() => {
  state.binding = 'vault-a'; state.browser = true; state.localWeb = false; observers.length = 0;
  vi.mocked(request).mockReset();
  vi.mocked(readBrowserAsset).mockReset().mockResolvedValue(new Blob(['image']));
  vi.stubGlobal('IntersectionObserver', VisibilityObserver);
  vi.stubGlobal('URL', class extends URL {
    static createObjectURL = vi.fn(() => 'blob:http://localhost/image');
    static revokeObjectURL = vi.fn();
  });
});
afterEach(async () => {
  releases.splice(0).forEach(release => release());
  pending.splice(0).forEach(resolve => resolve(new Blob(['image'])));
  await settle();
  document.body.replaceChildren();
  vi.unstubAllGlobals();
});

it('does not read clipped or offscreen lazy images and limits visible file reads to four', async () => {
  vi.mocked(readBrowserAsset).mockImplementation(() => new Promise(resolve => pending.push(resolve)));
  for (let index = 0; index < 30; index++) image(index);
  expect(readBrowserAsset).not.toHaveBeenCalled();
  expect(observers.every(observer => observer.options.root === null && !observer.options.rootMargin)).toBe(true);
  observers[0].show(false);
  expect(readBrowserAsset).not.toHaveBeenCalled();
  observers.slice(0, 10).forEach(observer => observer.show());
  expect(readBrowserAsset).toHaveBeenCalledTimes(4);
  pending.splice(0).forEach(resolve => resolve(new Blob(['image'])));
  await settle();
  expect(readBrowserAsset).toHaveBeenCalledTimes(8);
});

it('moves a visible cover ahead of earlier queued file reads', async () => {
  vi.mocked(readBrowserAsset).mockImplementation(() => new Promise(resolve => pending.push(resolve)));
  for (let index = 0; index < 5; index++) {
    image(index);
    observers.at(-1)!.show();
  }
  const cover = document.createElement('img');
  document.body.append(cover);
  releases.push(bindNoteImage(cover, 'memocard-asset://vault/assets/cover.png', undefined, { lazy: 'cover' }));
  observers.at(-1)!.show();
  expect(readBrowserAsset).toHaveBeenCalledTimes(4);
  pending.shift()!(new Blob(['image']));
  await settle();
  expect(readBrowserAsset).toHaveBeenLastCalledWith('assets/cover.png', 'vault-a');
});

it('waits for visibility before resolving a wiki image and skips unmounted queued reads', async () => {
  vi.mocked(readBrowserAsset).mockImplementation(() => new Promise(resolve => pending.push(resolve)));
  vi.mocked(request).mockResolvedValue({ kind: 'image', path: 'assets/resolved.png' });
  const source = `memocard-resolve:${encodeURIComponent(JSON.stringify({ target: 'resolved.png', sourcePath: 'notes/a.md', wiki: true }))}`;
  image(0, source);
  expect(request).not.toHaveBeenCalled();
  observers[0].show();
  await settle();
  expect(request).toHaveBeenCalledWith('resolveLink', { target: 'resolved.png', sourcePath: 'notes/a.md', wiki: true });
  for (let index = 1; index < 8; index++) { image(index); observers.at(-1)!.show(); }
  expect(readBrowserAsset).toHaveBeenCalledTimes(4);
  releases.splice(4).forEach(release => release());
  pending.splice(0).forEach(resolve => resolve(new Blob(['image'])));
  await settle();
  expect(readBrowserAsset).toHaveBeenCalledTimes(4);
});

it('discards in-flight and queued reads from a replaced vault binding', async () => {
  vi.mocked(readBrowserAsset).mockImplementation(() => new Promise(resolve => pending.push(resolve)));
  for (let index = 0; index < 8; index++) { image(index); observers.at(-1)!.show(); }
  expect(readBrowserAsset).toHaveBeenCalledTimes(4);
  state.binding = 'vault-b';
  pending.splice(0).forEach(resolve => resolve(new Blob(['image'])));
  await settle();
  expect(readBrowserAsset).toHaveBeenCalledTimes(4);
  expect(URL.createObjectURL).not.toHaveBeenCalled();
});

it('starts a visible image once even if intersection notifications were already queued', () => {
  vi.mocked(readBrowserAsset).mockImplementation(() => new Promise(resolve => pending.push(resolve)));
  const target = image(0), observer = observers[0];
  observer.show();
  observer.callback([intersection(target, true)], observer as unknown as IntersectionObserver);
  expect(readBrowserAsset).toHaveBeenCalledTimes(1);
  releases[0]();
  observer.callback([intersection(target, true)], observer as unknown as IntersectionObserver);
  expect(readBrowserAsset).toHaveBeenCalledTimes(1);
});

it('allows a failed visible binding to retry and suppresses failures after a vault switch', async () => {
  vi.mocked(readBrowserAsset).mockRejectedValueOnce(new Error('Missing image'));
  const failed = vi.fn(), target = document.createElement('img');
  document.body.append(target);
  const source = 'memocard-asset://vault/assets/retry.png';
  const release = bindNoteImage(target, source, failed, { lazy: true });
  observers.at(-1)!.show();
  await settle();
  expect(failed).toHaveBeenCalledOnce();
  release();
  releases.push(bindNoteImage(target, source, failed, { lazy: true }));
  observers.at(-1)!.show();
  await settle();
  expect(URL.createObjectURL).toHaveBeenCalledOnce();
  let reject!: (cause: Error) => void;
  vi.mocked(readBrowserAsset).mockReturnValue(new Promise((_resolve, no) => { reject = no; }));
  releases.push(bindNoteImage(document.createElement('img'), source, failed));
  state.binding = 'vault-b'; reject(new Error('Old vault is gone'));
  await settle();
  expect(failed).toHaveBeenCalledOnce();
});

it.each(['LINK_NOT_FOUND', 'AMBIGUOUS_LINK', 'SCAN_INCOMPLETE', 'UNKNOWN'])('reports only the safe resolution code %s', async code => {
  vi.mocked(request).mockRejectedValueOnce({code: code === 'UNKNOWN' ? 'private.jpg' : code, message:'private.jpg'});
  const target = document.createElement('img'), failed = vi.fn();
  releases.push(bindNoteImage(target, 'memocard-resolve:%7B%7D', failed, {lazy:'body'}));
  observers[0].show();
  await vi.dynamicImportSettled();
  expect(failed).toHaveBeenCalledWith(expect.objectContaining({stage:'resolve', code}));
  expect(target.hasAttribute('data-ui-tooltip')).toBe(false);
  expect(readBrowserAsset).not.toHaveBeenCalled();
});

it.each([[409, 'FILE_PENDING'], [401, 'WEB_UNAUTHORIZED'], [404, 'HTTP_404'], [200, 'INVALID_RESPONSE']] as const)(
  'does not mislabel a %i dimension response as a broken link', async (status, code) => {
    state.browser = false; state.localWeb = true;
    vi.mocked(request).mockResolvedValue({kind:'image', path:'assets/photo.jpg'});
    vi.stubGlobal('fetch', vi.fn(async () => new Response('{}', {status})));
    const target = document.createElement('img'), failed = vi.fn();
    releases.push(bindNoteImage(target, 'memocard-resolve:%7B%7D', failed, {lazy:'body'}));
    observers[0].show();
    await vi.waitFor(() => expect(failed).toHaveBeenCalledOnce());
    expect(failed).toHaveBeenCalledWith(expect.objectContaining({stage:'dimensions', code}));
    expect(target.hasAttribute('data-ui-tooltip')).toBe(false);
    releases.pop()!();
    expect(target.dataset.downloadPending).toBeUndefined();
  });

it('does not retry a missing browser file on a size observer tick', async () => {
  vi.useFakeTimers();
  try {
    await import('./body-image');
    await import('./body-resource');
    vi.mocked(readBrowserAsset).mockRejectedValue(new DOMException('private', 'NotFoundError'));
    const target = document.createElement('img'), failed = vi.fn();
    vi.spyOn(target, 'getBoundingClientRect').mockReturnValue(new DOMRect(0, 0, 360, 80));
    releases.push(bindNoteImage(target, 'memocard-asset://vault/assets/missing.jpg', failed, {lazy:'body'}));
    observers[0].show();
    await vi.dynamicImportSettled();
    await vi.advanceTimersByTimeAsync(150);
    expect(failed).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({stage:'preview', code:'FILE_NOT_FOUND'}));
  } finally { vi.useRealTimers(); }
});

it('keeps native lazy URL delivery in the browser loader without allocating JS assets', () => {
  state.browser = false;
  const target = image(0);
  expect(target.getAttribute('src')).toBe('memocard-asset://vault/assets/photo-0.png');
  expect(observers).toHaveLength(0);
  expect(readBrowserAsset).not.toHaveBeenCalled();
});

it('sets local Web candidate widths only when visible and falls back once on a variant error', async () => {
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: true, json: async () => ({ width: 800, height: 1600 }) }));
  state.browser = false;
  state.localWeb = true;
  const cover = document.createElement('img');
  cover.getBoundingClientRect = () => new DOMRect(0, 0, 299, 299);
  const preview = document.createElement('img');
  document.body.append(cover, preview);
  releases.push(bindNoteImage(cover, '/api/assets/cover%20one.jpg', undefined, { lazy: 'cover', cover: { preview, bind: bindResponsiveCover } }));
  expect(cover.getAttribute('src')).toBeNull();
  expect(preview.getAttribute('src')).toBeNull();
  observers.at(-1)!.show();
  expect(cover.getAttribute('fetchpriority')).toBe('high');
  expect(preview.getAttribute('fetchpriority')).toBe('high');
  await vi.waitFor(() => expect(cover.srcset).not.toBe(''));
  expect(cover.srcset).toBe('/api/cover-images/320x320/cover%20one.jpg 320w, /api/cover-images/640x640/cover%20one.jpg 640w, /api/cover-images/960x960/cover%20one.jpg 800w');
  expect(cover.getAttribute('src')).toBe('/api/cover-images/320x320/cover%20one.jpg');
  const failed = vi.fn();
  cover.addEventListener('error', failed);
  cover.dispatchEvent(new Event('error'));
  expect(cover.getAttribute('srcset')).toBeNull();
  expect(cover.getAttribute('src')).toBe('/api/cover-images/original/cover%20one.jpg');
  expect(failed).not.toHaveBeenCalled();
  cover.dispatchEvent(new Event('error'));
  expect(failed).toHaveBeenCalledOnce();
  expect(preview.getAttribute('src')).toBe('/api/cover-previews/cover%20one.jpg');
  expect(readBrowserAsset).not.toHaveBeenCalled();
  releases.at(-1)!();
  expect(preview.getAttribute('src')).toBeNull();
});

it('selects a sufficient cached local crop without starting a preview and blocks large original fallback', async () => {
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: true, json: async () => ({ width: 6000, height: 4000, cachedMask: 4 }) }));
  state.browser = false;
  state.localWeb = true;
  const cover = document.createElement('img'), preview = document.createElement('img');
  cover.getBoundingClientRect = () => new DOMRect(0, 0, 299, 299);
  document.body.append(cover, preview);
  const failed = vi.fn();
  releases.push(bindNoteImage(cover, '/api/assets/photo.jpg', failed, { lazy: 'cover', cover: { preview, bind: bindResponsiveCover } }));
  observers.at(-1)!.show();
  await vi.waitFor(() => expect(cover.srcset).toContain('960x960'));
  expect(cover.srcset).not.toContain('640x640');
  expect(preview.getAttribute('src')).toBeNull();
  cover.dispatchEvent(new Event('error'));
  expect(failed).toHaveBeenCalledOnce();
  expect(cover.src).not.toContain('/original/');
});

it('checks every clipping ancestor and listens to nested scrolls without IntersectionObserver', async () => {
  vi.stubGlobal('IntersectionObserver', undefined);
  const outer = document.createElement('div'), clip = document.createElement('div'), frame = document.createElement('span'), target = document.createElement('img');
  outer.style.overflowX = outer.style.overflowY = 'auto';
  clip.style.overflowX = clip.style.overflowY = 'hidden'; frame.dataset.imageState = 'loading';
  outer.append(clip); clip.append(frame); frame.append(target); document.body.append(outer);
  outer.getBoundingClientRect = () => new DOMRect(0, 0, 300, 300);
  clip.getBoundingClientRect = () => new DOMRect(0, 0, 300, 100);
  let top = 150;
  frame.getBoundingClientRect = () => new DOMRect(0, top, 160, 80);
  releases.push(bindNoteImage(target, 'memocard-asset://vault/assets/scroll.png', undefined, { lazy: true }));
  expect(readBrowserAsset).not.toHaveBeenCalled();
  top = 30;
  outer.dispatchEvent(new Event('scroll'));
  await vi.waitFor(() => expect(readBrowserAsset).toHaveBeenCalledTimes(1));
  releases.at(-1)!();
  expect(URL.revokeObjectURL).toHaveBeenCalledOnce();
});

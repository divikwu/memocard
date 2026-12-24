import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { bodyAssets, releaseImageURL, retainImageURL, StaleBodyImage, verifyViewerAsset, viewerResource } from '../../src/body-image';
import { edges } from '../../src/image-variants';
import type { ImageTarget } from '../../src/body-resource';
import { Button } from '../components/button';

type Point = { x: number; y: number };
const centered = { x: 0, y: 0, scale: 1 };
function chooseTarget(needed: number, ratio: number, width: number | undefined, previewOnly: boolean): ImageTarget {
  const desired = Math.min(needed, width ?? Infinity);
  if (!previewOnly && width && desired >= width) return 'original';
  const edge = edges.find(value => value >= desired);
  if (edge) return edge;
  const previewWidth = Math.ceil(2560 * Math.min(1, ratio));
  if (previewOnly) return previewWidth > edges[edges.length - 1] ? 'preview' : edges[edges.length - 1];
  return desired <= previewWidth ? 'preview' : 'original';
}

export function ZoomablePhoto({ origin, alt }: { origin: HTMLImageElement; alt: string }) {
  // The opener and viewer have independent lifetimes even if the body changes its responsive URL.
  const [seed] = useState(() => {
    const asset = { ...bodyAssets.get(origin)! };
    const url = origin.currentSrc || origin.src;
    if (/\.dng$/i.test(asset.source)) {
      const previewWidth = Math.ceil(2560 * Math.min(1, origin.naturalWidth / origin.naturalHeight));
      asset.previewOnly = true;
      asset.originalWidth = Math.min(asset.originalWidth ?? Infinity, previewWidth);
    }
    return { asset, url, width: asset.widths.get(url) ?? origin.naturalWidth, ratio: origin.naturalWidth / origin.naturalHeight };
  });
  const [photo, setPhoto] = useState({ url: seed.url, width: seed.width });
  const [error, setError] = useState<'stale' | 'upgrade'>();
  const [attempt, retry] = useState(0);
  const [view, setView] = useState(centered);
  const [densityWidth, setDensityWidth] = useState(0);
  const img = useRef<HTMLImageElement>(null);
  const lastTarget = useRef<ImageTarget | undefined>(undefined);
  const owned = useRef<string | undefined>(undefined);
  const currentView = useRef(centered);
  const livePointers = useRef(new Map<number, Point>());

  function changeView(scale: number, focus?: Point, move: Point = { x: 0, y: 0 }) {
    const el = img.current;
    if (!el) return;
    const previous = currentView.current;
    scale = Math.max(1, Math.min(8, scale));
    const rect = el.getBoundingClientRect();
    const cx = rect.left + rect.width / 2 - previous.x, cy = rect.top + rect.height / 2 - previous.y;
    const factor = scale / previous.scale;
    const offset = (old: number, anchor: number, delta: number, limit: number) =>
      Math.max(-limit, Math.min(limit, anchor + (old - anchor) * factor + delta));
    const next = { scale,
      x: offset(previous.x, focus ? focus.x - cx : 0, move.x, el.clientWidth * (scale - 1) / 2),
      y: offset(previous.y, focus ? focus.y - cy : 0, move.y, el.clientHeight * (scale - 1) / 2) };
    currentView.current = next;
    setView(next);
  }

  useLayoutEffect(() => {
    retainImageURL(seed.url);
    return () => {
      releaseImageURL(seed.url);
      if (owned.current) releaseImageURL(owned.current);
    };
  }, [seed]);

  useEffect(() => {
    const controller = new AbortController();
    const check = () => {
      if (document.visibilityState === 'hidden') return;
      void verifyViewerAsset(seed.asset, controller.signal).catch(() => {
        if (!controller.signal.aborted) setError('stale');
      });
    };
    check();
    window.addEventListener('focus', check, { signal: controller.signal });
    document.addEventListener('visibilitychange', check, { signal: controller.signal });
    return () => controller.abort();
  }, [seed]);

  useLayoutEffect(() => {
    const el = img.current;
    if (!el) return;
    const measure = () => setDensityWidth(el.clientWidth * (window.devicePixelRatio || 1));
    measure();
    const observer = typeof ResizeObserver === 'undefined' ? undefined : new ResizeObserver(measure);
    observer?.observe(el);
    let density: MediaQueryList | undefined;
    function watchDensity() {
      density?.removeEventListener('change', watchDensity);
      density = window.matchMedia?.(`(resolution: ${window.devicePixelRatio}dppx)`);
      density?.addEventListener('change', watchDensity);
      measure();
    }
    watchDensity();
    function wheel(event: WheelEvent) {
      event.preventDefault();
      changeView(currentView.current.scale * Math.exp(-Math.max(-200, Math.min(200, event.deltaY)) * 0.009),
        { x: event.clientX, y: event.clientY });
    }
    el.addEventListener('wheel', wheel, { passive: false });
    return () => { observer?.disconnect(); density?.removeEventListener('change', watchDensity); el.removeEventListener('wheel', wheel); };
  }, []);

  const required = Math.min(Math.round(densityWidth * view.scale), seed.asset.originalWidth ?? Infinity);
  const target = chooseTarget(required, seed.ratio, seed.asset.originalWidth, Boolean(seed.asset.previewOnly));
  const needsUpgrade = required > photo.width + 1;
  const stale = error === 'stale';
  useEffect(() => {
    if (!needsUpgrade || seed.asset.animated || lastTarget.current === target || stale) return;
    const controller = new AbortController();
    const { signal } = controller;
    let next: string | undefined;
    async function upgrade() {
      try {
        next = await viewerResource(seed.asset, target, signal);
        if (signal.aborted) return;
        const candidate = new Image();
        candidate.src = next;
        await candidate.decode();
        await verifyViewerAsset(seed.asset, signal);
        if (signal.aborted) return;
        lastTarget.current = target;
        if (candidate.naturalWidth > photo.width) {
          if (owned.current) releaseImageURL(owned.current);
          owned.current = next;
          setPhoto({ url: next, width: candidate.naturalWidth });
          next = undefined;
        }
        setError(undefined);
      } catch (cause) {
        if (!signal.aborted) {
          // An older cached thumbnail can lack the previewOnly hint.
          if ((cause as {code?: string})?.code === 'PREVIEW_LIMIT') {
            lastTarget.current = target;
            setError(undefined);
            return;
          }
          let denied = cause instanceof StaleBodyImage || (cause as {code?: string})?.code === 'UNAUTHORIZED';
          if (!denied) {
            try { await verifyViewerAsset(seed.asset, signal); }
            catch { denied = true; }
          }
          if (!signal.aborted) setError(denied ? 'stale' : 'upgrade');
        }
      } finally { if (next) releaseImageURL(next); }
    }
    const timer = window.setTimeout(() => { void upgrade(); }, 150);
    return () => { controller.abort(); window.clearTimeout(timer); };
  }, [seed, needsUpgrade, target, photo.width, attempt, stale]);

  if (error === 'stale') return <p role="alert">图片或笔记库授权已变更，请关闭后重新打开。</p>;
  return <>
    <img ref={img} data-zoomed={view.scale > 1 || undefined} className="note-viewer-image note-zoom-image" src={photo.url} alt={alt} draggable={false}
      style={{ width: `min(960px, 85%, ${76 * seed.ratio}cqh, ${seed.asset.originalWidth ?? 65535}px)`,
        transform: `translate(${view.x}px, ${view.y}px) scale(${view.scale})` }}
      onDoubleClick={e => changeView(view.scale === 1 ? 2 : 1, { x: e.clientX, y: e.clientY })}
      onPointerDown={e => { e.currentTarget.setPointerCapture(e.pointerId); livePointers.current.set(e.pointerId, { x: e.clientX, y: e.clientY }); }}
      onPointerMove={e => {
        const points = livePointers.current, old = points.get(e.pointerId);
        if (!old) return;
        const other = [...points].find(([id]) => id !== e.pointerId)?.[1];
        const next = { x: e.clientX, y: e.clientY };
        points.set(e.pointerId, next);
        if (other) {
          const distance = (p: Point) => Math.hypot(p.x - other.x, p.y - other.y);
          const previous = distance(old);
          if (previous > 0) changeView(currentView.current.scale * distance(next) / previous,
            { x: (old.x + other.x) / 2, y: (old.y + other.y) / 2 }, { x: (next.x - old.x) / 2, y: (next.y - old.y) / 2 });
        } else changeView(currentView.current.scale, undefined, { x: next.x - old.x, y: next.y - old.y });
      }} onLostPointerCapture={e => livePointers.current.delete(e.pointerId)} />
    <div className="note-viewer-zoom">
      <Button variant="outline" size="sm" aria-label="缩小图片" disabled={view.scale <= 1} onClick={() => changeView(view.scale / 1.5)}>−</Button>
      <Button variant="outline" size="sm" aria-label="重置图片缩放" onClick={() => changeView(1)}>{Math.round(view.scale * 100)}%</Button>
      <Button variant="outline" size="sm" aria-label="放大图片" disabled={view.scale >= 8} onClick={() => changeView(view.scale * 1.5)}>＋</Button>
      {error === 'upgrade' && <Button variant="outline" size="sm" onClick={() => { setError(undefined); retry(n => n + 1); }}>重试高清图</Button>}
    </div>
  </>;
}

import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { HugeiconsIcon } from '@hugeicons/react';
import ArrowUpRight01Icon from '@hugeicons/core-free-icons/ArrowUpRight01Icon';
import Location01Icon from '@hugeicons/core-free-icons/Location01Icon';
import { isLocalWeb, request } from '../../src/bridge';
import type { ViewerPhotoInfo } from '../../src/photo-info';
import { drawAppleMap, photoMapLink, type PhotoMapTarget } from '../../src/photo-map';
import type { loadVectorMap } from '../../src/photo-vector-map';
import { Button } from '../components/button';
import { useThemeScopeProps } from '../components/theme-scope';
import { CheckIcon, CopyIcon } from '../icons';

type VectorMap = Awaited<ReturnType<typeof loadVectorMap>>;

export function PhotoLocation({ info, thumbnail }: { info: ViewerPhotoInfo; thumbnail?: string }) {
  const { latitude, longitude, path, vaultBinding } = info;
  const place = info.place?.trim();
  if (latitude == null || longitude == null || !Number.isFinite(latitude) || !Number.isFinite(longitude)
    || Math.abs(latitude) > 90 || Math.abs(longitude) > 180) {
    return place ? <div className="photo-info-card"><div>{place}</div></div> : null;
  }
  return <LocationCard key={JSON.stringify([vaultBinding, path, latitude, longitude])}
    target={{ latitude, longitude, path, vaultBinding }} place={place} thumbnail={thumbnail} />;
}

function useMapPreview({ latitude, longitude, path, vaultBinding }: PhotoMapTarget) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const dark = useThemeScopeProps()['data-ui-theme'] === 'dark';
  const nativeDark = isLocalWeb && dark;
  const [map, setMap] = useState<VectorMap | 'apple' | 'failed'>();
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    const observer = new IntersectionObserver(([entry]) => {
      if (!entry.isIntersecting) return;
      observer.disconnect();
      setVisible(true);
    });
    observer.observe(canvas.current!);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (!visible) return;
    const node = canvas.current!;
    let controller: AbortController | undefined;
    let timer: ReturnType<typeof setTimeout>;
    let previousWidth = 0;
    const resize = new ResizeObserver(([entry]) => {
      const width = Math.round(entry.contentRect.width);
      if (width === previousWidth) return;
      previousWidth = width;
      clearTimeout(timer);
      controller?.abort();
      if (!width) return;
      const next = new AbortController();
      controller = next;
      const { signal } = next;
      timer = setTimeout(async () => {
        try {
          if (!node.getContext('2d')) throw new Error('无法绘制地图');
          if (isLocalWeb) {
            await drawAppleMap(node, { path, vaultBinding, latitude, longitude }, width, nativeDark, signal);
            if (!signal.aborted) setMap('apple');
          } else {
            const { loadVectorMap } = await import('../../src/photo-vector-map');
            const data = await loadVectorMap({ latitude, longitude }, width, 160, signal);
            if (!signal.aborted) setMap(data);
          }
        } catch {
          if (signal.aborted) return;
          next.abort();
          setMap('failed');
        }
      }, 100);
    });
    resize.observe(node);
    return () => { resize.disconnect(); clearTimeout(timer); controller?.abort(); };
  }, [visible, path, vaultBinding, latitude, longitude, nativeDark]);

  // The geometry belongs only to this mounted photo. Repaint without another tile request.
  useLayoutEffect(() => {
    if (typeof map !== 'object') return;
    const context = canvas.current!.getContext('2d')!;
    let resolution: MediaQueryList;
    const paint = () => {
      map.draw(context, dark);
      resolution = window.matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
      resolution.addEventListener('change', paint, { once: true });
    };
    paint();
    return () => resolution.removeEventListener('change', paint);
  }, [map, dark]);
  return { canvas, visible, state: !map ? 'loading' : map === 'failed' ? 'failed' : 'ready' };
}

function usePhotoPlace({ path, vaultBinding, latitude, longitude }: PhotoMapTarget, place: string | undefined, visible: boolean) {
  const [resolved, setResolved] = useState<string>();
  const lookup = isLocalWeb && !place;
  // A name belongs to the visible photo, independent of snapshot size, theme and availability.
  useEffect(() => {
    if (!visible || !lookup) return;
    const controller = new AbortController();
    const { signal } = controller;
    const timer = setTimeout(async () => {
      const result = await request<{ place?: string }>('getPhotoPlace', { path, vaultBinding, latitude, longitude }, signal)
        .catch(() => undefined);
      if (!signal.aborted) setResolved(result?.place?.trim() || '拍摄地点');
    }, 100);
    return () => { clearTimeout(timer); controller.abort(); };
  }, [visible, lookup, path, vaultBinding, latitude, longitude]);
  return place || (lookup ? resolved ?? '正在查询地点…' : '拍摄地点');
}

function LocationCard({ target, place: originalPlace, thumbnail }: { target: PhotoMapTarget; place?: string; thumbnail?: string }) {
  const { canvas, visible, state } = useMapPreview(target);
  const place = usePhotoPlace(target, originalPlace, visible);
  const coordinates = target.latitude.toFixed(6) + ', ' + target.longitude.toFixed(6);
  const [badThumbnail, setBadThumbnail] = useState<string>();
  const [feedback, setFeedback] = useState<'copied' | 'manual' | 'openFailed'>();
  useEffect(() => {
    if (feedback !== 'copied') return;
    const timer = setTimeout(() => setFeedback(undefined), 2000);
    return () => clearTimeout(timer);
  }, [feedback]);

  async function copy() {
    try {
      await navigator.clipboard.writeText(coordinates);
      setFeedback('copied');
    } catch { setFeedback('manual'); }
  }
  const label = '在地图中查看 ' + place;
  const href = photoMapLink(target, navigator.userAgent);
  const content = <>
    <span className="photo-map" data-state={state}>
      <canvas ref={canvas} aria-hidden="true" />
      {state === 'ready' ? <span className="photo-marker">
        {thumbnail && thumbnail !== badThumbnail
          ? <img src={thumbnail} alt="" onError={() => setBadThumbnail(thumbnail)} />
          : <HugeiconsIcon icon={Location01Icon} aria-hidden="true" size={20} />}
      </span> : <span>{state === 'failed' ? '地图预览暂不可用' : '正在加载地图…'}</span>}
    </span>
    <span className="photo-place">
      <span>{place}</span><HugeiconsIcon icon={ArrowUpRight01Icon} size={16} aria-hidden="true" />
    </span>
  </>;
  return <>
    <div className="photo-location">
      {isLocalWeb
        ? <Button variant="ghost" className="photo-place-open" aria-label={label}
            onClick={() => {
              setFeedback(undefined);
              void request('openPhotoMap', target).catch(() => setFeedback('openFailed'));
            }}>{content}</Button>
        : <a className="photo-place-open" aria-label={label} href={href}
            target={href.startsWith('geo:') ? undefined : '_blank'} rel="noopener noreferrer">{content}</a>}
      {state === 'ready' && (isLocalWeb
        ? <span className="photo-map-credit">Apple 地图</span>
        : <a className="photo-map-credit" href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">© OpenStreetMap</a>)}
      <Button size="icon-lg" variant="ghost" className="photo-place-copy" onClick={copy} title="复制坐标" aria-label="复制坐标">
        {feedback === 'copied' ? <CheckIcon aria-hidden="true" /> : <CopyIcon aria-hidden="true" />}
      </Button>
    </div>
    {feedback === 'copied' && <span className="sr-only" role="status">已复制坐标</span>}
    {(feedback === 'manual' || feedback === 'openFailed') && <div className="photo-place-feedback" role="status">
      {feedback === 'manual' ? <>请手动复制坐标<div>{coordinates}</div></> : '无法打开地图'}
    </div>}
  </>;
}

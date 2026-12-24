import { useCallback, useLayoutEffect, useMemo, useRef, useState, type RefObject } from 'react';
import { bindNoteImage } from './note-image';
import { isBrowserVault } from './client-mode';
import { getBrowserVaultBinding } from './browser-runtime';
import type { ImageFailure } from './image-failure';

const imageDimensions = new Map<string, { binding: ReturnType<typeof getBrowserVaultBinding>; width: number; height: number }>();

// Both renderers preserve decoded geometry without reusing URLs across vault bindings.
export function useNoteImage(source: string, lazy: boolean | 'cover' | 'body' = false, cover?: {
  preview: RefObject<HTMLImageElement | null>; bind: typeof import('./responsive-cover').bindResponsiveCover;
}) {
  const ref = useRef<HTMLImageElement>(null);
  const preview = cover?.preview, bindCover = cover?.bind;
  const binding = isBrowserVault ? getBrowserVaultBinding() : null;
  const cached = imageDimensions.get(source);
  const dimensions = cached?.binding === binding ? cached : undefined;
  const resolved = useRef<string | undefined>(undefined);
  // A → B → A must start a fresh read even if B never completed.
  const initial = useMemo(() => ({ source, binding }), [source, binding]);
  const [attempt, setAttempt] = useState<{ initial: typeof initial; ratio?: string; automatic: boolean }>();
  const active = attempt?.initial === initial ? attempt : undefined;
  const read = active ?? initial;
  const [result, setResult] = useState<{ read: typeof read; url?: string; failure?: ImageFailure }>();
  const current = result?.read === read ? result : undefined;
  const failure = current?.failure;
  const state = !current ? 'loading' : failure ? 'failed' : 'loaded';
  const onLoaded = useCallback(() => {
    const image = ref.current;
    if (lazy !== 'cover' && image?.naturalWidth) {
      imageDimensions.set(source, { binding, width: image.naturalWidth, height: image.naturalHeight });
      if (imageDimensions.size > 128) imageDimensions.delete(imageDimensions.keys().next().value!);
    }
    setResult({ read, url: resolved.current });
  }, [source, binding, read, lazy]);
  const reportFailure = useCallback((failure: ImageFailure) => {
    setResult({ read, failure });
  }, [read]);
  const retry = useCallback((automatic: boolean) => {
    if (isBrowserVault && getBrowserVaultBinding() !== binding) return;
    const image = ref.current;
    image?.removeAttribute('src');
    setAttempt({ initial, automatic, ratio: image?.style.aspectRatio });
  }, [initial, binding]);
  useLayoutEffect(() => {
    if (!active?.automatic) return failure?.onRecovery?.(() => retry(true));
  }, [active, failure, retry]);
  useLayoutEffect(() => {
    const image = ref.current;
    if (!image) return;
    resolved.current = undefined;
    if (active?.ratio) image.style.aspectRatio = active.ratio;
    const release = bindNoteImage(image, source, reportFailure, { lazy, cover: preview && bindCover ? { preview: preview.current, bind: bindCover } : undefined, onResolved: url => { resolved.current = url; } });
    if (!isBrowserVault && !source.startsWith('memocard-resolve:') && image.complete && image.naturalWidth > 0) onLoaded();
    return release;
  }, [source, binding, active, lazy, preview, bindCover, onLoaded, reportFailure]);
  return { ref, state, failure, resolvedSource: current?.url, dimensions, onLoaded, retry: () => retry(false),
    onFailed: () => reportFailure({ stage: 'decode', code: 'UNKNOWN' }) };
}

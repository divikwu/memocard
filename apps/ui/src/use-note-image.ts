import { useCallback, useLayoutEffect, useRef, useState, type RefObject } from 'react';
import { bindNoteImage } from './note-image';
import { isBrowserVault } from './client-mode';
import { getBrowserVaultBinding } from './browser-runtime';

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
  const [attempt, setAttempt] = useState(0);
  const [result, setResult] = useState<{ source: string; binding: typeof binding; attempt: number; state: 'loaded' | 'failed'; url?: string }>();
  const state = result?.source === source && result.binding === binding && result.attempt === attempt ? result.state : 'loading';
  const onLoaded = useCallback(() => {
    const image = ref.current;
    if (lazy !== 'cover' && image?.naturalWidth) {
      imageDimensions.set(source, { binding, width: image.naturalWidth, height: image.naturalHeight });
      if (imageDimensions.size > 128) imageDimensions.delete(imageDimensions.keys().next().value!);
    }
    setResult({ source, binding, attempt, state: 'loaded', url: resolved.current });
  }, [source, binding, attempt, lazy]);
  const onFailed = useCallback(() => setResult({ source, binding, attempt, state: 'failed' }), [source, binding, attempt]);
  useLayoutEffect(() => {
    const image = ref.current;
    if (!image) return;
    resolved.current = undefined;
    const release = bindNoteImage(image, source, onFailed, { lazy, cover: preview && bindCover ? { preview: preview.current, bind: bindCover } : undefined, onResolved: url => { resolved.current = url; } });
    if (!isBrowserVault && !source.startsWith('memocard-resolve:') && image.complete && image.naturalWidth > 0) onLoaded();
    return release;
  }, [source, binding, lazy, preview, bindCover, onLoaded, onFailed]);
  return { ref, state, resolvedSource: state === 'loaded' ? result?.url : undefined, dimensions, onLoaded, onFailed, retry: () => {
    // Explicit retry must reassign even the same native/local URL after failure.
    ref.current?.removeAttribute('src');
    setAttempt(value => value + 1);
  } };
}

export const edges = [320, 640, 960, 1280, 1920];
export const variants = new Map<string, Blob>();
let retainedBytes = 0;
const byteBudget = 32 * 1024 * 1024;

export function rememberVariant(key: string, blob: Blob) {
  const previous = variants.get(key);
  if (previous) retainedBytes -= previous.size;
  variants.delete(key);
  variants.set(key, blob);
  retainedBytes += blob.size;
  while (retainedBytes > byteBudget || variants.size > 128) {
    const [oldKey, oldest] = variants.entries().next().value!;
    variants.delete(oldKey);
    retainedBytes -= oldest.size;
  }
}

export function observeImageSize(image: HTMLImageElement, update: () => void) {
  // During a window drag many nearby aspect ratios are transient. Only render the settled crop.
  let timer: number | undefined;
  function schedule() {
    window.clearTimeout(timer);
    timer = window.setTimeout(update, 100);
  }
  const observer = typeof ResizeObserver === 'undefined' ? undefined : new ResizeObserver(schedule);
  observer?.observe(image);
  let density: MediaQueryList | undefined;
  function watchDensity() {
    density?.removeEventListener('change', watchDensity);
    density = window.matchMedia?.(`(resolution: ${window.devicePixelRatio}dppx)`);
    density?.addEventListener('change', watchDensity);
    schedule();
  }
  watchDensity();
  update();
  window.addEventListener('resize', schedule);
  return () => {
    window.clearTimeout(timer);
    observer?.disconnect();
    density?.removeEventListener('change', watchDensity);
    window.removeEventListener('resize', schedule);
  };
}

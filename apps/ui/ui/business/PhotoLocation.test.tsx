// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { PhotoLocation } from './PhotoLocation';

const host = vi.hoisted(() => ({ local: false, request: vi.fn() }));
vi.mock('../../src/bridge', () => ({ get isLocalWeb() { return host.local; }, request: host.request }));
const photo = { live: false, path: 'a.jpg', vaultBinding: 'test', latitude: 0, longitude: -1.23456789 };

afterEach(() => {
  cleanup();
  host.local = false;
  host.request.mockReset();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

it('keeps a place without a complete valid point as plain text and omits an empty location', () => {
  const view = render(<PhotoLocation info={{ ...photo, latitude: undefined, place: 'Near East Side' }} />);
  expect(view.container.textContent).toBe('Near East Side');
  expect(view.container.querySelector('canvas,a,button')).toBeNull();
  for (const longitude of [undefined, Infinity, NaN, 181]) {
    view.rerender(<PhotoLocation info={{ ...photo, longitude, place: '  ' }} />);
    expect(view.container.textContent).toBe('');
    expect(view.container.querySelector('canvas,a,button')).toBeNull();
  }
});

it('uses a generic link until a name is known and drops pending copy results on a photo change', async () => {
  let finish!: () => void;
  const pending = new Promise<void>(resolve => { finish = resolve; });
  const writeText = vi.fn().mockRejectedValueOnce(new Error()).mockReturnValueOnce(pending);
  vi.stubGlobal('navigator', { userAgent: 'Android', clipboard: { writeText } });
  const view = render(<PhotoLocation info={photo} />);
  const link = screen.getByRole('link', { name: '在地图中查看 拍摄地点' });
  expect(link.getAttribute('href')).toBe('geo:0,0?q=0,-1.23456789');
  expect(link.getAttribute('target')).toBeNull();
  expect(view.container.textContent).not.toContain('-1.234');
  const copy = screen.getByRole('button', { name: '复制坐标' });
  fireEvent.click(copy);
  expect(await screen.findByText('0.000000, -1.234568')).toBeTruthy();
  fireEvent.click(copy);
  view.rerender(<PhotoLocation info={{ ...photo, path: 'b.jpg', place: '北岸' }} />);
  await act(async () => finish());
  expect(screen.getByText('北岸')).toBeTruthy();
  expect(view.container.textContent).not.toMatch(/手动|已复制|-1\.234/);
});

function observePreview() {
  vi.stubGlobal('IntersectionObserver', class {
    constructor(private callback: (records: unknown[]) => void) {}
    observe() { this.callback([{ isIntersecting: true }]); }
    disconnect() {}
  });
  vi.stubGlobal('ResizeObserver', class {
    constructor(private callback: (records: unknown[]) => void) {}
    observe() { this.callback([{ contentRect: { width: 345, height: 160 } }]); }
    disconnect() {}
  });
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue({} as CanvasRenderingContext2D);
}

it('cancels an obsolete vector request and ignores its late failure', async () => {
  observePreview();
  let fail!: () => void;
  const pending = new Promise<Response>((_, reject) => { fail = () => reject(new Error()); });
  const fetch = vi.fn().mockReturnValue(pending);
  vi.stubGlobal('fetch', fetch);
  const view = render(<PhotoLocation info={photo} />);
  await waitFor(() => expect(fetch).toHaveBeenCalled());
  expect(host.request).not.toHaveBeenCalled();
  view.rerender(<PhotoLocation info={{ ...photo, path: 'other.jpg', longitude: undefined, place: '河岸' }} />);
  for (const [, options] of fetch.mock.calls) expect(options.signal.aborted).toBe(true);
  await act(async () => fail());
  expect(view.container.textContent).toBe('河岸');
});

it('keeps Mac failures on the authenticated bridge without exposing coordinates or fetching tiles', async () => {
  host.local = true;
  observePreview();
  vi.stubGlobal('fetch', vi.fn());
  host.request.mockRejectedValue(new Error('unavailable'));
  const view = render(<PhotoLocation info={{ ...photo, place: '海岸' }} />);
  await screen.findByText('地图预览暂不可用');
  const { path, vaultBinding, latitude, longitude } = photo;
  const target = { path, vaultBinding, latitude, longitude };
  expect(host.request.mock.calls[0].slice(0, 2)).toEqual(['getPhotoMap', { ...target, width: 345, dark: false }]);
  fireEvent.click(screen.getByRole('button', { name: '在地图中查看 海岸' }));
  await screen.findByText('无法打开地图');
  expect(host.request).toHaveBeenCalledWith('openPhotoMap', target);
  expect(host.request.mock.calls.map(([operation]) => operation)).toEqual(['getPhotoMap', 'openPhotoMap']);
  expect(view.container.textContent).not.toContain('-1.234');
  expect(screen.queryByRole('link')).toBeNull();
  expect(fetch).not.toHaveBeenCalled();
});

it('looks up a missing Mac place once even when the map fails and keeps the original pin', async () => {
  host.local = true;
  observePreview();
  host.request.mockImplementation(async operation => {
    if (operation === 'getPhotoPlace') return { place: '上海 · 外滩' };
    if (operation === 'getPhotoMap') throw new Error('no preview');
  });
  const view = render(<PhotoLocation info={{ ...photo, place: '  ' }} />);
  await screen.findByText('地图预览暂不可用');
  const button = await screen.findByRole('button', { name: '在地图中查看 上海 · 外滩' });
  const { path, vaultBinding, latitude, longitude } = photo;
  const target = { path, vaultBinding, latitude, longitude };
  expect(host.request).toHaveBeenCalledWith('getPhotoPlace', target, expect.any(AbortSignal));
  view.rerender(<PhotoLocation info={photo} thumbnail="sample.jpg" />);
  fireEvent.click(button);
  expect(host.request).toHaveBeenCalledWith('openPhotoMap', target);
  expect(host.request.mock.calls.filter(([op]) => op === 'getPhotoPlace')).toHaveLength(1);
});

it.each(['empty', 'offline'])('drops stale Apple names on switch and handles an %s lookup', async failure => {
  host.local = true;
  observePreview();
  let finish!: (data: { place: string }) => void;
  const pending = new Promise(resolve => { finish = resolve; });
  host.request.mockImplementation(async (operation, target) => {
    if (operation === 'getPhotoPlace' && target.path === photo.path) return pending;
    if (operation === 'getPhotoPlace' && failure === 'empty') return {};
    throw new Error('offline');
  });
  const view = render(<PhotoLocation info={photo} />);
  await waitFor(() => expect(host.request.mock.calls.some(([op]) => op === 'getPhotoPlace')).toBe(true));
  const signal = host.request.mock.calls.find(([op]) => op === 'getPhotoPlace')![2];
  view.rerender(<PhotoLocation info={{ ...photo, path: 'b.jpg' }} />);
  expect(signal.aborted).toBe(true);
  await screen.findByText('拍摄地点');
  await act(async () => finish({ place: '上一张的地点' }));
  expect(view.container.textContent).not.toContain('上一张的地点');
  expect(screen.getByRole('button', { name: '在地图中查看 拍摄地点' })).toBeTruthy();
});

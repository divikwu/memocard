// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { VaultImage as NoteImage } from './NoteMarkdown';
import { describeFailure } from '../../src/image-failure';
import { bindNoteImage } from '../../src/note-image';

vi.mock('../../src/note-image', () => ({bindNoteImage:vi.fn(() => vi.fn())}));
const runtime = vi.hoisted(() => ({ browser: false, binding: null as string | null }));
vi.mock('../../src/bridge', () => ({ get isBrowserVault() { return runtime.browser; }, isLocalWeb:false, getBrowserVaultBinding:()=>runtime.binding }));
afterEach(() => { runtime.browser = false; runtime.binding = null; cleanup(); vi.clearAllMocks(); vi.restoreAllMocks(); });

it('reserves supplied dimensions and clears busy state after decoding the image', () => {
  render(<NoteImage source="/image.png" alt="封面" width={640} height={320} />);
  const button = screen.getByRole('button', {name:'查看大图 封面'});
  const image = screen.getByRole('img', {name:'封面'});
  expect(button.getAttribute('aria-busy')).toBe('true');
  expect(image.getAttribute('width')).toBe('640');
  expect(image.getAttribute('height')).toBe('320');
  fireEvent.load(image);
  expect(button.getAttribute('aria-busy')).toBe('false');
  expect(button.getAttribute('data-image-state')).toBe('loaded');
});

it('starts loading a changed source and disposes the previous vault binding', () => {
  const dispose = vi.fn();
  vi.mocked(bindNoteImage).mockReturnValue(dispose);
  const view = render(<NoteImage source="/first.png" alt="封面" />);
  fireEvent.load(screen.getByRole('img', {name:'封面'}));
  view.rerender(<NoteImage source="/second.png" alt="封面" />);
  expect(dispose).toHaveBeenCalledOnce();
  expect(screen.getByRole('button', {name:'查看大图 封面'}).getAttribute('aria-busy')).toBe('true');
  fireEvent.error(screen.getByRole('img', {name:'封面'}));
  expect(screen.getByText('图片暂时无法读取')).toBeTruthy();
  expect(screen.getByRole('button', {name:'查看大图 封面'}).getAttribute('aria-busy')).toBe('false');
});

it('restores a decoded image before paint when switching back to it', () => {
  vi.spyOn(HTMLImageElement.prototype, 'complete', 'get').mockReturnValue(true);
  vi.spyOn(HTMLImageElement.prototype, 'naturalWidth', 'get').mockReturnValue(600);
  vi.spyOn(HTMLImageElement.prototype, 'naturalHeight', 'get').mockReturnValue(900);
  const first = render(<NoteImage source="/cached-switch.png" alt="照片" loading="lazy" />);
  first.unmount();
  render(<NoteImage source="/cached-switch.png" alt="照片" loading="lazy" />);
  const image = screen.getByRole('img', { name: '照片' });
  expect(image.getAttribute('width')).toBe('600');
  expect(image.getAttribute('height')).toBe('900');
  expect(image.hasAttribute('loading')).toBe(false);
  expect(screen.getByRole('button', { name: '查看大图 照片' }).getAttribute('data-image-state')).toBe('loaded');
});

it('reserves known image dimensions while a remounted image is still loading', () => {
  const first = render(<NoteImage source="/reserved-switch.png" alt="照片" loading="lazy" />);
  const image = screen.getByRole('img', { name: '照片' });
  Object.defineProperties(image, { naturalWidth: { value: 640 }, naturalHeight: { value: 320 } });
  fireEvent.load(image);
  first.unmount();
  render(<NoteImage source="/reserved-switch.png" alt="照片" loading="lazy" />);
  const restored = screen.getByRole('img', { name: '照片' });
  expect(restored.getAttribute('width')).toBe('640');
  expect(restored.getAttribute('height')).toBe('320');
  expect(screen.getByRole('button', { name: '查看大图 照片' }).getAttribute('data-image-sized')).toBe('true');
});

it('does not mistake the previous image for a newly resolving link', () => {
  vi.spyOn(HTMLImageElement.prototype, 'complete', 'get').mockReturnValue(true);
  vi.spyOn(HTMLImageElement.prototype, 'naturalWidth', 'get').mockReturnValue(600);
  vi.spyOn(HTMLImageElement.prototype, 'naturalHeight', 'get').mockReturnValue(900);
  const view = render(<NoteImage source="/previous-decoded.png" alt="照片" />);
  view.rerender(<NoteImage source="memocard-resolve:pending" alt="照片" />);
  expect(screen.getByRole('button', { name: '查看大图 照片' }).getAttribute('data-image-state')).toBe('loading');
});

it('keeps editor images eager, Markdown images lazy, and compact images noninteractive', () => {
  const view = render(<NoteImage source="/eager.png" alt="编辑图片" />);
  expect(screen.getByRole('img').hasAttribute('loading')).toBe(false);
  view.rerender(<NoteImage source="/lazy.png" alt="摘要图片" loading="lazy" interactive={false} />);
  expect(screen.getByRole('img').getAttribute('loading')).toBe('lazy');
  expect(screen.queryByRole('button')).toBeNull();
});

it('offers only an independent retry on failure and preserves the image and geometry', () => {
  render(<NoteImage body source="/retry.png" alt="照片" width={640} height={320} loading="lazy" />);
  const image = screen.getByRole('img', { name: '照片' });
  fireEvent.error(image);
  const feedback = screen.getByText('图片暂时无法显示');
  expect(feedback.closest('button')).toBeNull();
  expect(screen.queryByRole('button', {name:'查看大图 照片'})).toBeNull();
  const attempts = vi.mocked(bindNoteImage).mock.calls.length;
  fireEvent.click(within(feedback.parentElement!).getByRole('button', { name: '重试读取图片 照片' }));
  expect(bindNoteImage).toHaveBeenCalledTimes(attempts + 1);
  expect(screen.getByRole('img')).toBe(image);
  expect(screen.queryByText('重试')).toBeNull();
  expect(screen.getByRole('button', { name: '查看大图 照片' }).hasAttribute('disabled')).toBe(true);
  expect(screen.getByRole('button', { name: '查看大图 照片' }).getAttribute('aria-busy')).toBe('true');
  expect(image.getAttribute('width')).toBe('640');
  expect(image.getAttribute('height')).toBe('320');
  fireEvent.load(image);
  expect(screen.getByRole('button', {name:'查看大图 照片'}).getAttribute('data-image-state')).toBe('loaded');
  expect(screen.queryByRole('button', { name: '重试读取图片 照片' })).toBeNull();
});

it('keeps read-only failures passive and hides an unavailable Live Photo badge', () => {
  const view = render(<NoteImage body source="/api/assets/a.livephoto/cover.jpg" alt="照片" />);
  fireEvent.error(screen.getByRole('img'));
  expect(screen.queryByText(/实况/)).toBeNull();
  view.rerender(<NoteImage body source="/api/assets/b.jpg" alt="照片" interactive={false} />);
  fireEvent.error(screen.getByRole('img'));
  expect(screen.getByText('图片暂时无法显示')).toBeTruthy();
  expect(screen.queryByRole('button')).toBeNull();
});

it('retries only a transient failure once when the vault is readable and clears stale errors', () => {
  runtime.browser = true; runtime.binding = 'vault-a';
  const view = render(<NoteImage body source="memocard-resolve:a" alt="图片" />);
  const calls = vi.mocked(bindNoteImage).mock.calls;
  const failed = calls.at(-1)![2]!;
  act(() => failed(describeFailure('resolve', 'SCAN_INCOMPLETE')));
  expect(screen.getByText('笔记库仍在读取')).toBeTruthy();
  const ready = () => fireEvent(window, new Event('memocard:vault-read-ready'));
  ready();
  expect(calls).toHaveLength(2);
  act(() => calls.at(-1)![2]!(describeFailure('resolve', 'SCAN_INCOMPLETE')));
  ready();
  expect(calls).toHaveLength(2);
  view.rerender(<NoteImage body source="memocard-resolve:b" alt="图片" />);
  act(() => calls.at(-1)![2]!(describeFailure('resolve', 'AMBIGUOUS_LINK')));
  ready();
  expect(calls).toHaveLength(3);
  expect(screen.getByText('有多张同名图片，请使用完整路径')).toBeTruthy();
  view.rerender(<NoteImage body source="memocard-resolve:c" alt="图片" />);
  view.rerender(<NoteImage body source="memocard-resolve:b" alt="图片" />);
  expect(screen.queryByText('有多张同名图片，请使用完整路径')).toBeNull();
});

it('does not reserve dimensions cached for another vault binding', () => {
  runtime.browser = true; runtime.binding = 'vault-a';
  const first = render(<NoteImage source="memocard-asset://vault/assets/isolated.png" alt="封面" loading="lazy" />);
  const image = screen.getByRole('img');
  Object.defineProperties(image, { naturalWidth: { value: 640 }, naturalHeight: { value: 320 } });
  fireEvent.load(image); first.unmount();
  runtime.binding = 'vault-b';
  render(<NoteImage source="memocard-asset://vault/assets/isolated.png" alt="封面" loading="lazy" />);
  expect(screen.getByRole('img').hasAttribute('width')).toBe(false);
  expect(screen.getByRole('img').hasAttribute('height')).toBe(false);
  expect(screen.getByRole('img').getAttribute('loading')).toBe('lazy');
  expect(screen.getByRole('button', { name: '查看大图 封面' }).getAttribute('aria-busy')).toBe('true');
});

it('explains a confirmed preview limit without retrying or opening a broken photo', () => {
  render(<NoteImage body source="/api/assets/large.jpg" alt="照片" />);
  const failed = vi.mocked(bindNoteImage).mock.calls.at(-1)![2]!;
  act(() => failed(describeFailure('dimensions', 'PREVIEW_LIMIT')));
  expect(screen.getByRole('status').textContent).toBe('当前设备暂时无法预览此图片');
  expect(screen.queryByRole('button')).toBeNull();
  fireEvent(window, new Event('memocard:vault-read-ready'));
  expect(bindNoteImage).toHaveBeenCalledOnce();
});

// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { renderMermaidSVG } from 'beautiful-mermaid';
import { MermaidContent } from './NoteMarkdown';

vi.mock('beautiful-mermaid', () => ({ renderMermaidSVG: vi.fn((source: string) => `<svg xmlns="http://www.w3.org/2000/svg"><text>${source}</text></svg>`) }));
beforeEach(() => {
  vi.useFakeTimers();
  vi.stubGlobal('ResizeObserver', class { observe() {} unobserve() {} disconnect() {} });
});
afterEach(() => { cleanup(); vi.useRealTimers(); vi.clearAllMocks(); vi.unstubAllGlobals(); });

it('activates the focused display mode with arrow keys without replacing source content', async () => {
  vi.useRealTimers();
  const user = userEvent.setup();
  render(<MermaidContent source="A"><pre contentEditable>A</pre></MermaidContent>);
  const source = screen.getByText('A');
  await user.click(screen.getByRole('tab', { name: '仅源码' }));
  await user.keyboard('{ArrowRight}');
  expect(screen.getByRole('tab', { name: '仅图形' }).getAttribute('aria-selected')).toBe('true');
  expect(source.closest<HTMLElement>('.note-mermaid-source')!.hidden).toBe(true);
  await user.keyboard('{End}');
  expect(screen.getByRole('tab', { name: '源码与图形' }).getAttribute('aria-selected')).toBe('true');
  expect(screen.getByText('A')).toBe(source);
  expect(source.closest<HTMLElement>('.note-mermaid-source')!.hidden).toBe(false);
});

it('debounces source typing and cancels stale or unmounted diagram work', async () => {
  const view = render(<MermaidContent source="A"><pre>A</pre></MermaidContent>);
  await act(() => vi.advanceTimersByTimeAsync(179));
  expect(renderMermaidSVG).not.toHaveBeenCalled();
  view.rerender(<MermaidContent source="B"><pre>B</pre></MermaidContent>);
  await act(() => vi.advanceTimersByTimeAsync(179));
  expect(renderMermaidSVG).not.toHaveBeenCalled();
  await act(async () => {
    await vi.advanceTimersByTimeAsync(1);
    await vi.dynamicImportSettled();
  });
  expect(renderMermaidSVG).toHaveBeenCalledOnce();
  expect(renderMermaidSVG).toHaveBeenCalledWith('B', expect.any(Object));
  view.rerender(<MermaidContent source="C"><pre>C</pre></MermaidContent>);
  view.unmount();
  await act(() => vi.advanceTimersByTimeAsync(180));
  expect(renderMermaidSVG).toHaveBeenCalledOnce();
});

it('keeps source editable, prevents toolbar editing, and closes fullscreen on its blank area', async () => {
  vi.useRealTimers();
  render(<MermaidContent source="A"><pre contentEditable>A</pre></MermaidContent>);
  expect(screen.getByRole('tablist').getAttribute('contenteditable')).toBe('false');
  expect(screen.getByText('A').getAttribute('contenteditable')).toBe('true');
  fireEvent.click(await screen.findByRole('button', { name: '放大 Mermaid 图表' }));
  const viewer = await screen.findByRole('dialog', { name: 'Mermaid 图表' });
  expect(screen.queryByRole('button', { name: '照片信息' })).toBeNull();
  fireEvent.click(screen.getByRole('region', { name: 'Mermaid 大图，可滚动' }));
  expect(screen.getByRole('dialog', { name: 'Mermaid 图表' })).toBe(viewer);
  fireEvent.click(viewer);
  await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Mermaid 图表' })).toBeNull());
});

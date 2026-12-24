import { PbfWriter } from 'pbf';
import { loadVectorMap } from './photo-vector-map';
import { describe, expect, it, vi } from 'vitest';
import { photoMapLink, visibleTiles } from './photo-map';

describe('photo location preview', () => {
  it('uses the photo point for handoff on Apple devices and Android', () => {
    const point = { latitude: 0, longitude: -2.5071398 };
    const link = new URL(photoMapLink(point, 'iPhone'));
    expect(link.origin).toBe('https://maps.apple.com');
    expect(link.searchParams.get('ll')).toBe('0,-2.5071398');
    expect(photoMapLink(point, 'Android')).toBe('geo:0,0?q=0,-2.5071398');
  });

  it('centers zero coordinates and requests only the four intersecting Shortbread tiles', () => {
    const tiles = visibleTiles({ latitude: 0, longitude: 0 }, 400, 160);
    expect(tiles.map(({ url, left, top }) => [new URL(url).pathname, left, top])).toEqual([
      ['/shortbread_v1/14/8191/8191.mvt', -312, -432], ['/shortbread_v1/14/8192/8191.mvt', 200, -432],
      ['/shortbread_v1/14/8191/8192.mvt', -312, 80], ['/shortbread_v1/14/8192/8192.mvt', 200, 80],
    ]);
    expect(visibleTiles({ latitude: 0, longitude: 0 }, 1024, 160)).toHaveLength(4);
  });

  it('wraps the date line and never requests nonexistent polar tiles', () => {
    const left = visibleTiles({ latitude: 0, longitude: -180 }, 375, 160);
    expect(left).toEqual(visibleTiles({ latitude: 0, longitude: 180 }, 375, 160));
    expect(left[0].url).toContain('/16383/');
    expect(left[1].url).toContain('/0/');
    for (const latitude of [90, -90, 85.0511, -85.0511]) {
      expect(visibleTiles({ latitude, longitude: 0 }, 375, 160)).toEqual([]);
    }
  });
});

it('reserves space for the photo and attribution when labeling Shortbread streets', async () => {
  // The point is at (233, 233) within a single 512px tile. Each label spans a 100px line.
  const tile = new PbfWriter();
  const labels = [['标记下', 183, 233], ['署名下', 275, 302], ['环湖路', 105, 190]] as const;
  tile.writeMessage(3, (_, layer) => {
    layer.writeVarintField(15, 2);
    layer.writeVarintField(5, 512);
    layer.writeStringField(1, 'street_labels');
    layer.writeStringField(3, 'kind');
    layer.writeStringField(3, 'name');
    for (const value of ['primary', ...labels.map(([name]) => name)]) {
      layer.writeMessage(4, (_, field) => field.writeStringField(1, value), null);
    }
    labels.forEach(([, x, y], index) => layer.writeMessage(2, (_, line) => {
      line.writePackedVarint(2, [0, 0, 1, index + 1]);
      line.writeVarintField(3, 2);
      line.writePackedVarint(4, [9, x * 2, y * 2, 10, 200, 0]);
    }, null));
  }, null);
  const fillText = vi.fn();
  const context = { canvas: {}, fillText, measureText: () => ({width: 36}), fillRect() {}, scale() {}, save() {},
    translate() {}, beginPath() {}, rect() {}, clip() {}, restore() {}, rotate() {}, strokeText() {} };
  vi.stubGlobal('fetch', vi.fn(async () => new Response(new Uint8Array(tile.finish()))));
  vi.stubGlobal('window', { devicePixelRatio: 2 });
  try {
    const map = await loadVectorMap({ latitude: -0.01, longitude: 0.01 }, 320, 160, new AbortController().signal);
    map.draw(context as unknown as CanvasRenderingContext2D, false);
    expect(fillText.mock.calls).toEqual([['环湖路', 0, 0]]);
  } finally { vi.unstubAllGlobals(); }
});

import { request } from './bridge';

export type PhotoPoint = { latitude: number; longitude: number };
export type PhotoMapTarget = PhotoPoint & { path: string; vaultBinding: string };

export function photoMapLink({ latitude, longitude }: PhotoPoint, userAgent: string) {
  const point = latitude + ',' + longitude;
  return /Android/i.test(userAgent)
    ? 'geo:0,0?q=' + point
    : 'https://maps.apple.com/?ll=' + point + '&q=' + encodeURIComponent('拍摄地点');
}

// Shortbread z14 at 512 CSS px has the same footprint as z15 at 256 px.
export const tileSize = 512;
export function visibleTiles({ latitude, longitude }: PhotoPoint, width: number, height: number) {
  const zoom = 14;
  const count = 2 ** zoom;
  const world = count * tileSize;
  if (!(width > 0 && height > 0 && Math.abs(latitude) <= 85.05112878 && Math.abs(longitude) <= 180)) return [];
  const left = Math.round((longitude + 180) / 360 * world - width / 2);
  const northing = Math.asinh(Math.tan(latitude * Math.PI / 180)) / Math.PI;
  const top = Math.round((1 - northing) / 2 * world - height / 2);
  // Wrap only the longitude. Do not move a polar shot to the edge of the map.
  if (top < 0 || top + height > world) return [];
  const tiles = [];
  for (let y = Math.floor(top / tileSize); y * tileSize < top + height; y++) {
    for (let x = Math.floor(left / tileSize); x * tileSize < left + width; x++) {
      const url = `https://vector.openstreetmap.org/shortbread_v1/${zoom}/${(x + count) % count}/${y}.mvt`;
      tiles.push({ url, left: x * tileSize - left, top: y * tileSize - top });
    }
  }
  return tiles;
}

export async function drawAppleMap(canvas: HTMLCanvasElement, target: PhotoMapTarget, width: number, dark: boolean, signal: AbortSignal) {
  const { image } = await request<{ image: string }>('getPhotoMap', { ...target, width, dark }, signal);
  if (signal.aborted) return;
  // Decode the authenticated response locally without allowing data: or blob: in the Mac page's CSP.
  const png = Uint8Array.from(atob(image), c => c.charCodeAt(0));
  const bitmap = await createImageBitmap(new Blob([png], { type: 'image/png' }));
  try {
    if (signal.aborted) return;
    canvas.width = bitmap.width;
    canvas.height = bitmap.height;
    const context = canvas.getContext('2d');
    if (!context) throw new Error('无法绘制地图');
    context.drawImage(bitmap, 0, 0);
  } finally { bitmap.close(); }
}

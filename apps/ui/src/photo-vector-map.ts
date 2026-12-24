import { VectorTile, type VectorTileFeature } from '@mapbox/vector-tile';
import { PbfReader } from 'pbf';
import { tileSize, visibleTiles, type PhotoPoint } from './photo-map';

const day = {
  land: '#f7f4ec', park: '#cde9bb', forest: '#b8dfa8', sand: '#f7f0df', water: '#8cdbf5',
  building: '#ebe7dd', edge: '#dedbd1', street: '#fff', main: '#b3b4b7', freeway: '#ffcf77',
  text: '#555962', halo: '#ffffffdc',
};
const night: typeof day = {
  land: '#282a30', park: '#244331', forest: '#1e392c', sand: '#393534', water: '#13364f',
  building: '#33353d', edge: '#202229', street: '#474a53', main: '#636871', freeway: '#b28a47',
  text: '#e1e3e9', halo: '#24262edc',
};

const roadKinds: Record<string, string> = {
  motorway: 'freeway', trunk: 'main', primary: 'main', secondary: 'main',
  tertiary: 'street', residential: 'street', unclassified: 'street', living_street: 'street',
  pedestrian: 'lane', service: 'lane', footway: 'path', path: 'path', track: 'path',
};
const green = new Set(['park', 'grass', 'grassland', 'garden', 'meadow', 'golf_course', 'recreation_ground']);

function mapLayer(layer: string, { properties }: VectorTileFeature) {
  const kind = String(properties.kind);
  if (layer === 'land' || layer === 'sites') {
    if (green.has(kind)) return 'park';
    if (kind === 'forest') return 'forest';
    if (kind === 'sand' || kind === 'beach') return 'sand';
    return;
  }
  if (layer !== 'streets') return layer;
  if (properties.tunnel) return;
  return properties.link ? 'ramp' : roadKinds[kind];
}

type Label = { name: string; x: number; y: number; angle: number; length: number };

function roadLabels(feature: VectorTileFeature, x: number, y: number, scale: number, labels: Label[]) {
  const props = feature.properties;
  const name = props.name;
  if (typeof name !== 'string' || !['main', 'freeway', 'street'].includes(roadKinds[String(props.kind)])) return;
  const text = name.replace(/^(North|South|East|West) /, word => word[0] + ' ')
    .replace(/ Boulevard$/, ' Blvd').replace(/ Street$/, ' St').replace(/ Road$/, ' Rd');
  for (const line of feature.loadGeometry()) {
    for (let j = 1; j < line.length; j++) {
      const a = line[j - 1], b = line[j];
      const dx = b.x - a.x, dy = b.y - a.y;
      const length = Math.hypot(dx, dy) * scale;
      if (length < 28) continue;
      // On long roads the photo can cover the midpoint. Try both ends, too.
      for (const t of length > 140 ? [0.5, 0.22, 0.78] : [0.5]) {
        labels.push({ name: text, length: 2 * length * Math.min(t, 1 - t), angle: Math.atan(dy / dx),
          x: x + (a.x + t * dx) * scale, y: y + (a.y + t * dy) * scale });
      }
    }
  }
}

const layers = ['land', 'sites', 'ocean', 'water_polygons', 'water_lines', 'pier_polygons', 'buildings', 'streets', 'street_labels'];

function tilePaths(tile: VectorTile, x: number, y: number, labels: Label[]) {
  const paths = new Map<string, Path2D>();
  for (const name of layers) {
    const layer = tile.layers[name];
    if (!layer) continue;
    const scale = tileSize / layer.extent;
    for (let i = 0; i < layer.length; i++) {
      const feature = layer.feature(i);
      if (name === 'street_labels') {
        roadLabels(feature, x, y, scale, labels);
        continue;
      }
      const key = mapLayer(name, feature);
      if (!key) continue;
      const path = paths.get(key) ?? new Path2D();
      paths.set(key, path);
      for (const line of feature.loadGeometry()) {
        path.moveTo(line[0].x * scale, line[0].y * scale);
        for (let j = 1; j < line.length; j++) path.lineTo(line[j].x * scale, line[j].y * scale);
        if (feature.type === 3) path.closePath();
      }
    }
  }
  return { paths, x, y };
}

function paintTile(ctx: CanvasRenderingContext2D, { paths, x, y }: ReturnType<typeof tilePaths>, colors: typeof day) {
  ctx.save();
  ctx.translate(x, y);
  ctx.beginPath();
  ctx.rect(0, 0, tileSize, tileSize);
  ctx.clip();
  function fill(key: string, color: string) {
    const path = paths.get(key);
    if (path) {
      ctx.fillStyle = color;
      ctx.fill(path);
    }
  }
  function stroke(key: string, width: number, color: string) {
    const path = paths.get(key);
    if (path) {
      ctx.lineWidth = width;
      ctx.strokeStyle = color;
      ctx.stroke(path);
    }
  }
  fill('park', colors.park);
  fill('forest', colors.forest);
  fill('sand', colors.sand);
  fill('ocean', colors.water);
  fill('water_polygons', colors.water);
  stroke('water_lines', 2, colors.water);
  fill('pier_polygons', colors.land);
  fill('buildings', colors.building);
  stroke('path', 1, colors.street);
  stroke('lane', 1.8, colors.street);
  stroke('street', 4.5, colors.edge);
  stroke('street', 3.5, colors.street);
  stroke('main', 4.5, colors.main);
  stroke('ramp', 2, colors.freeway);
  stroke('freeway', 4, colors.freeway);
  ctx.restore();
}

function paintLabels(ctx: CanvasRenderingContext2D, labels: Label[], width: number, height: number, colors: typeof day) {
  ctx.font = '500 11px system-ui, sans-serif';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.lineWidth = 2.5;
  ctx.strokeStyle = colors.halo;
  ctx.fillStyle = colors.text;
  const placed: Label[] = [];
  for (const label of labels) {
    const { name, x, y, angle, length } = label;
    const half = ctx.measureText(name).width / 2 + 3;
    const w = Math.abs(Math.cos(angle)) * half + 7, h = Math.abs(Math.sin(angle)) * half + 7;
    if (length < half * 2 || x < w || y < h || x + w > width || y + h > height) continue;
    // Keep the attribution and the photo marker clear.
    if (y + h > height - 24 && x + w > width - 128) continue;
    if (Math.abs(x - width / 2) < w + 24 && Math.abs(y - height / 2) < h + 24) continue;
    if (placed.some(p => p.name === name || Math.hypot(x - p.x, y - p.y) < 100)) continue;
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(angle);
    ctx.strokeText(name, 0, 0);
    ctx.fillText(name, 0, 0);
    ctx.restore();
    placed.push(label);
    if (placed.length === 2) break;
  }
}

export async function loadVectorMap(point: PhotoPoint, width: number, height: number, signal: AbortSignal) {
  const tiles = visibleTiles(point, width, height);
  if (!tiles.length) throw new Error('Outside map coverage');
  signal.throwIfAborted();
  const labels: Label[] = [];
  const data = await Promise.all(tiles.map(async ({ url, left, top }) => {
    const response = await fetch(url, { signal, referrerPolicy: 'origin', credentials: 'omit' });
    if (!response.ok) throw new Error('Map tile unavailable');
    const bytes = await response.arrayBuffer();
    signal.throwIfAborted();
    if (!bytes.byteLength) throw new Error('Empty map tile');
    const tile = new VectorTile(new PbfReader(bytes));
    return tilePaths(tile, left, top, labels);
  }));
  labels.sort((a, b) => b.length - a.length);

  return {
    draw(ctx: CanvasRenderingContext2D, dark: boolean) {
      const colors = dark ? night : day;
      const ratio = Math.min(window.devicePixelRatio || 1, 3);
      ctx.canvas.width = Math.round(width * ratio);
      ctx.canvas.height = Math.round(height * ratio);
      ctx.scale(ctx.canvas.width / width, ctx.canvas.height / height);
      ctx.lineCap = ctx.lineJoin = 'round';
      ctx.fillStyle = colors.land;
      ctx.fillRect(0, 0, width, height);
      for (const tile of data) paintTile(ctx, tile, colors);
      paintLabels(ctx, labels, width, height, colors);
    },
  };
}

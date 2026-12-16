// Model units are texels in the head quadrant. The pivot sits between the ears.
export type Pose = {
  yaw: number; pitch: number; roll: number; bob: number;
  eyeX: number; eyeY: number; blink: number; wink: number;
  smile: number; brow: number; push: number; yawn: number;
};

type Point = [number, number];
type Project = (x: number, y: number, z: number) => Point;
const step = 10;
const columns = 62;
const rows = 62;
const skull = Array.from({ length: (columns + 1) * (rows + 1) }, (_, i) => {
  const u = i % (columns + 1) * step;
  const v = Math.floor(i / (columns + 1)) * step + 6;
  const x = u - 335;
  const y = v - 356;
  const falloff = (w: number, h: number, center: number) => Math.exp(-((x / w) ** 2 + ((v - center) / h) ** 2));
  const width = 243 + 64 / (1 + Math.exp((v - 294) / 22));
  const z = 222 * Math.sqrt(Math.max(0.025, 1 - (x / width) ** 2 - (y / 350) ** 2))
    + 49 * falloff(43, 59, 454) + 27 * falloff(102, 68, 523);
  return { u, v, x, y, z, mouth: falloff(96, 42, 516), brow: falloff(166, 25, 326) };
});

// Small software texture rasterizer, so the preview also runs without WebGL.
// Each face uses its three projected vertices to interpolate the artwork UVs.
function triangle(pixels: ImageData, texture: Uint8ClampedArray, a: Point, b: Point, c: Point, index: number, stride: number) {
  const dx = b[0] - a[0], dy = b[1] - a[1], ex = c[0] - a[0], ey = c[1] - a[1];
  const det = dx * ey - dy * ex;
  if (det <= 0) return;
  const left = Math.max(0, Math.ceil(Math.min(a[0], b[0], c[0])));
  const right = Math.min(pixels.width - 1, Math.max(a[0], b[0], c[0]));
  const top = Math.max(0, Math.ceil(Math.min(a[1], b[1], c[1])));
  const bottom = Math.min(pixels.height - 1, Math.max(a[1], b[1], c[1]));
  const { u, v } = skull[index];
  for (let y = top; y <= bottom; y++) {
    for (let x = left; x <= right; x++) {
      const s = ((x - a[0]) * ey - (y - a[1]) * ex) / det;
      const t = ((y - a[1]) * dx - (x - a[0]) * dy) / det;
      if (s < -1e-6 || t < -1e-6 || s + t > 1.000001) continue;
      const tx = u + s * stride, ty = v + t * stride;
      const ix = Math.floor(tx), iy = Math.floor(ty);
      const fx = tx - ix, fy = ty - iy;
      let src = (iy * 627 + ix) * 4, dst = (y * pixels.width + x) * 4;
      for (let k = 0; k < 4; k++, src++, dst++) {
        pixels.data[dst] = (texture[src] * (1 - fx) + texture[src + 4] * fx) * (1 - fy)
          + (texture[src + 2508] * (1 - fx) + texture[src + 2512] * fx) * fy;
      }
    }
  }
}

function eye(ctx: CanvasRenderingContext2D, side: number, pose: Pose) {
  const open = 1 - Math.max(pose.blink, side === -1 ? pose.wink : 0);
  ctx.save();
  ctx.translate(336 + side * 84, 389);
  ctx.scale(side, 1);
  const lid = new Path2D();
  lid.moveTo(-49, 5);
  lid.bezierCurveTo(-35, -1 - open * 36, 9, 14 - open * 55, 49, -2);
  const bowl = new Path2D(lid);
  bowl.bezierCurveTo(22, 8 + open * 11, -17, 4 + open * 16, -49, 5);
  ctx.save();
  ctx.clip(bowl);
  const white = ctx.createLinearGradient(0, -29, 0, 17);
  white.addColorStop(0, "#6d352a");
  white.addColorStop(0.54, "#f9ede4");
  white.addColorStop(1, "#efc7b0");
  ctx.fillStyle = white;
  ctx.fillRect(-50, -45, 100, 70);
  ctx.translate(-4 + pose.eyeX * side * 16, -6 + pose.eyeY * 10);
  const iris = ctx.createRadialGradient(0, 6, 5, 0, 0, 22);
  iris.addColorStop(0, "#1d100d");
  iris.addColorStop(0.55, "#98512a");
  iris.addColorStop(1, "#20100f");
  for (const [x, y, radius, color] of [
    [0, 0, 22, iris], [0, -2, 13, "#180f10"], [-6 * side, -9, 5, "#fff"], [9 * side, 4, 2.5, "#ffe5c7"],
  ] as const) {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(x, y, radius, 0, Math.PI * 2);
    ctx.fill();
  }
  ctx.restore();
  ctx.lineWidth = 6;
  ctx.strokeStyle = "#481e16";
  ctx.stroke(lid);
  ctx.restore();
}

function glasses(ctx: CanvasRenderingContext2D, project: Project, push: number) {
  const point = (x: number, y: number, z = 249) => project(x, y - push * 11, z);
  const frame = new Path2D();
  frame.moveTo(...point(-24, 9));
  frame.quadraticCurveTo(...point(0, -1), ...point(24, 9));
  for (const side of [-1, 1]) {
    const p = (x: number, y: number) => point(side * x, y, 249 - x * 0.11);
    const lens = new Path2D();
    lens.moveTo(...p(26, 34));
    lens.bezierCurveTo(...p(15, -3), ...p(18, -11), ...p(53, -13));
    lens.bezierCurveTo(...p(104, -17), ...p(183, -19), ...p(175, 8));
    lens.bezierCurveTo(...p(167, 82), ...p(155, 88), ...p(106, 88));
    lens.bezierCurveTo(...p(46, 89), ...p(37, 86), ...p(26, 34));
    const shine = ctx.createLinearGradient(...p(45, 0), ...p(135, 75));
    shine.addColorStop(0, "#a4daff04");
    shine.addColorStop(0.55, "#fff2");
    shine.addColorStop(0.6, "#ffffff06");
    ctx.fillStyle = shine;
    ctx.fill(lens);
    frame.addPath(lens);
    const hinge = p(174, 1);
    const ear = point(side * 180, 2, 29);
    if (side * (ear[0] - hinge[0]) > 0) {
      frame.moveTo(...hinge);
      frame.lineTo(...ear);
    }
  }
  ctx.lineJoin = "round";
  ctx.strokeStyle = "#272126";
  ctx.lineWidth = 8.5;
  ctx.stroke(frame);
  ctx.translate(0, -0.5);
  ctx.lineWidth = 5;
  ctx.strokeStyle = "#504e50";
  ctx.stroke(frame);
}

export function createHead(studio: HTMLImageElement) {
  const face = document.createElement("canvas");
  face.width = face.height = 627;
  const uv = face.getContext("2d", { willReadFrequently: true })!;
  uv.drawImage(studio, 0, 0);
  const texture = uv.getImageData(0, 0, 627, 627).data;
  const layer = document.createElement("canvas");
  layer.width = layer.height = 360;
  const surface = layer.getContext("2d")!;
  const pixels = surface.createImageData(360, 360);
  function paintFace(pose: Pose) {
    uv.clearRect(175, 343, 320, 220);
    uv.drawImage(studio, 175, 343, 320, 220, 175, 343, 320, 220);
    eye(uv, -1, pose);
    eye(uv, 1, pose);
    const { yawn, smile } = pose;
    const gap = 45 * yawn + Math.max(0, smile) * 10;
    if (gap > 0) {
      uv.beginPath();
      uv.moveTo(265, 508);
      uv.bezierCurveTo(301, 520, 376, 524, 415, 501);
      uv.bezierCurveTo(376, 524 + gap, 301, 520 + gap, 265, 508);
      const lip = uv.createLinearGradient(0, 516, 0, 516 + gap);
      lip.addColorStop(0, yawn ? "#5e201c" : "#fff5ed");
      lip.addColorStop(0.57, yawn ? "#902f2e" : "#ffe9dc");
      lip.addColorStop(0.66, "#d77369");
      uv.fillStyle = lip;
      uv.fill();
    }
    const patch = uv.getImageData(175, 343, 320, 220).data;
    for (let row = 0; row < 220; row++) {
      texture.set(patch.subarray(row * 1280, (row + 1) * 1280), ((row + 343) * 627 + 175) * 4);
    }
  }
  let previous: Pose | undefined;
  return (ctx: CanvasRenderingContext2D, pose: Pose) => {
    const { yaw, pitch, roll, bob } = pose;
    const cy = Math.cos(yaw), sy = Math.sin(yaw), cp = Math.cos(pitch), sp = Math.sin(pitch);
    const cr = Math.cos(roll), sr = Math.sin(roll);
    const project: Project = (x, y, z) => {
      const h = x * cy + z * sy;
      const k = y * cp + (z * cy - x * sy) * sp;
      return [h * cr - k * sr, k * cr + h * sr];
    };
    // A breath moves the whole head. Reuse its last projection while the face is still.
    if (!previous || (Object.keys(pose) as (keyof Pose)[]).some(key =>
      key !== "bob" && Math.abs(pose[key] - previous![key]) > 0.0001)) {
      paintFace(pose);
      previous = pose;
      const vertices = skull.map(({ x, y, z, mouth, brow }) => {
        const [px, py] = project(x * (1 + 0.23 * pose.smile * mouth), y + (5 * pose.smile + 8 * pose.yawn) * mouth - 14 * brow * pose.brow, z);
        return [180 + px / 2, 180 + py / 2] as Point;
      });
      pixels.data.fill(0);
      for (let i = 0; i < rows * (columns + 1); i++) {
        if (i % (columns + 1) === columns) continue;
        const end = i + columns + 2;
        triangle(pixels, texture, vertices[i], vertices[i + 1], vertices[end - 1], i, step);
        triangle(pixels, texture, vertices[end], vertices[end - 1], vertices[i + 1], end, -step);
      }
      surface.putImageData(pixels, 0, 0);
    }
    ctx.drawImage(layer, 30, 6 + bob, 120, 120);
    ctx.save();
    ctx.translate(90, 66 + bob);
    ctx.scale(1 / 6, 1 / 6);
    glasses(ctx, project, pose.push);
    ctx.restore();
  };
}

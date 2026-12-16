// Run with Node and ImageMagick 7. All cells share a 288 x 432 stage.
import { execFileSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL(".", import.meta.url)));
const fixtures = "../../../../../apps/ui/mascot-fixtures/memocard-devin-v3";
const W = 288, H = 432, ground = 420;
const raw = ["-depth", "8", "rgba:-"];
const size = (w, h) => ["-size", w + "x" + h, ...raw];
const convert = (args, input) => execFileSync("magick", args, { input, maxBuffer: 20000000 });
const cells = Array.from({ length: 9 }, (_, i) => i);
const master = convert(["default-refined.png", "-resize", "238x357", "-background", "none",
  "-extent", "288x432-25-64", ...raw]);

function pack(name, frames) {
  const atlas = Buffer.alloc(W * H * 4 * 9);
  frames.forEach((frame, i) => {
    for (let y = 0; y < H; y++) {
      const row = Math.floor(i / 3) * H + y;
      frame.copy(atlas, (3 * row + i % 3) * W * 4, y * W * 4, (y + 1) * W * 4);
    }
  });
  convert([...size(W * 3, H * 3), "-channel", "A", "-level", "8%,98%", "+channel",
    "-strip", "-quality", "94", "-define", "webp:method=5", fixtures + "-body-" + name + ".webp"], atlas);
}

// Shared stationary artwork below the collar or the upper thigh prevents foot drift.
function join(frame, start, end, base = master) {
  for (let y = start; y < end; y++) {
    const mix = (y - start) / (end - start);
    for (let p = y * W * 4; p < (y + 1) * W * 4; p += 4) {
      const a = (1 - mix) * frame[p + 3], b = mix * base[p + 3];
      if (a + b) for (let c = p; c < p + 3; c++) {
        frame[c] = Math.round((frame[c] * a + base[c] * b) / (a + b));
      }
      frame[p + 3] = Math.round(a + b);
    }
  }
  base.copy(frame, end * W * 4, end * W * 4);
}

function span(data, y) {
  let left = 341, right = -1;
  for (let x = 0; x < 341; x++) {
    if (data[(y * 341 + x) * 4 + 3] > 127) {
      left = Math.min(left, x);
      right = x;
    }
  }
  return [left, right];
}

let idle;
for (const file of readdirSync("sources").filter(s => s.endsWith(".png"))) {
  const name = file.slice(0, -4);
  const sheet = convert(["sources/" + file, "-resize", "1023x1536!", ...raw]);
  // Two source sheets have a white matte with partial alpha around the silhouettes.
  if (name === "music" || name === "depart") {
    for (let p = 0; p < sheet.length; p += 4) {
      const coverage = (sheet[p + 3] - 214) / 27;
      const edge = (247 - Math.min(sheet[p], sheet[p + 1], sheet[p + 2])) / 26;
      sheet[p + 3] = Math.round(255 * Math.max(0, Math.min(1, coverage, edge)));
    }
  }
  const poses = cells.map(i => {
    // Raised hands extend past the two original row boundaries.
    const cuts = name === "stretch" ? [0, 484, 990, 1536] : [0, 512, 1024, 1536];
    const row = Math.floor(i / 3), h = cuts[row + 1] - cuts[row];
    const data = Buffer.alloc(341 * h * 4);
    for (let y = 0; y < h; y++) {
      const offset = ((cuts[row] + y) * 3 + i % 3) * 341 * 4;
      sheet.copy(data, y * 341 * 4, offset, offset + 341 * 4);
    }
    const rows = Array.from({ length: h }, (_, y) => y).filter(y => {
      const [l, r] = span(data, y);
      return r - l > 5;
    });
    const foot = rows.at(-1) + 1;
    return { data, foot, h, height: foot - rows[0] };
  });
  // One scale per sheet, anchored on the leg axis rather than moving hands.
  const height = poses.map(p => p.height).sort((a, b) => a - b)[4];
  const scale = 346 / height;
  const frames = poses.map(({ data, foot, h }, i) => {
    const [l, r] = span(data, Math.round(foot - height * 0.30));
    const axis = name === "depart" ? [145, 145, 145, 145, 151, 156, 156, 156, 151][i] : 141;
    const x = Math.round(axis - (l + r) * scale / 2);
    const y = Math.round(ground - foot * scale);
    const frame = convert([...size(341, h), "-resize", scale * 100 + "%", "-background", "none",
      "-extent", "288x432-" + x + "-" + y, ...raw], data);
    const lowHand = (name === "coffee" && i < 2) || (name === "signs" && i === 6)
      || (name === "stretch" && i < 2) || (name === "music" && i === 0);
    if (name !== "depart") join(frame, lowHand ? 308 : 277, lowHand ? 323 : 297);
    return frame;
  });
  if (name === "idle") idle = frames;
  pack(name, frames);
}

// The portrait atlas is read-only. Bake the gaze, neck and shoulders into each full frame.
for (const name of ["directions", "gaze", "half", "closed", "turn", "inhale", "exhale"]) {
  const source = ["turn", "inhale", "exhale"].includes(name) ? "directions" : name;
  pack(name, cells.map(i => {
    const shoulders = name === "inhale" ? idle[2] : name === "exhale" ? idle[1]
      : name === "gaze" || name === "turn" || i % 3 === 1 ? master
      : i % 3 === 2 ? idle[7] : idle[3];
    if (i === 4 && (source === "directions" || name === "gaze")) {
      const neutral = Buffer.from(master);
      join(neutral, 136, 144, shoulders);
      return neutral;
    }
    const head = convert([fixtures + "-" + source + ".webp", "-crop",
      "360x360+" + (i % 3 * 360) + "+" + (Math.floor(i / 3) * 360), "+repage",
      "-resize", "110x110", "-background", "none", "-extent", "288x432-90-" + (i >= 6 ? 62 : 65), ...raw]);
    // Keep one jaw shadow. At the sides of the neck the body owns the collar edge.
    join(head, 136, 144, shoulders);
    for (let y = 131; y < 144; y++) {
      for (let x = 114; x < 178; x++) {
        if (Math.abs(x - 145) < 12) continue;
        const p = (y * W + x) * 4;
        shoulders.copy(head, p, p, p + 4);
      }
    }
    return head;
  }));
}

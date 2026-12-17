// Run with Node and ImageMagick 7. Pack whole frames for the shared DevinBody player.
import { execFileSync } from "node:child_process";
import { readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";

process.chdir(fileURLToPath(new URL(".", import.meta.url)));
const prefix = "../../../../../apps/ui/mascot-fixtures/memocard-devin-q-";
const W = 288, H = 432, ground = 420;
const raw = ["-depth", "8", "rgba:-"];
const size = (w, h) => ["-size", w + "x" + h, ...raw];
const convert = (args, input) => execFileSync("magick", args, { input, maxBuffer: 20000000 });
const cells = Array.from({ length: 9 }, (_, i) => i);
const master = convert(["master.png", "-resize", "246x369", "-background", "none",
  "-extent", "288x432-21-56", ...raw]);

function pack(name, frames) {
  const atlas = Buffer.alloc(W * H * 4 * 9);
  frames.forEach((frame, i) => {
    // Catch changes in size, shading or camera position on face-only transitions before encoding.
    const stationary = ["directions", "turn", "gaze", "half", "closed"].includes(name)
      || expression[name]?.includes(i);
    if (stationary && !frame.subarray(186 * W * 4).equals(master.subarray(186 * W * 4))) {
      throw new Error(`Body drift in ${name}[${i}]`);
    }
    for (let y = 0; y < H; y++) {
      const row = Math.floor(i / 3) * H + y;
      frame.copy(atlas, (3 * row + i % 3) * W * 4, y * W * 4, (y + 1) * W * 4);
    }
  });
  convert([...size(W * 3, H * 3), "-channel", "A", "-level", "8%,98%", "+channel",
    "-strip", "-quality", "94", "-define", "webp:method=5", prefix + name + ".webp"], atlas);
}

function blend(frame, base, p, mix, q = p) {
  const a = (1 - mix) * frame[p + 3], b = mix * base[q + 3];
  if (a + b) for (let c = 0; c < 3; c++) {
    frame[p + c] = Math.round((frame[p + c] * a + base[q + c] * b) / (a + b));
  }
  frame[p + 3] = Math.round(a + b);
}

function join(frame, start, end, base = master) {
  for (let y = start; y < end; y++) {
    for (let p = y * W * 4; p < (y + 1) * W * 4; p += 4) {
      blend(frame, base, p, (y - start) / (end - start));
    }
  }
  base.copy(frame, end * W * 4, end * W * 4);
  return frame;
}

// Keep the chin shadow inside the collar, without importing the source shoulders.
function portrait(face, base, chin, center = 145, leftFloor = 162) {
  for (let y = 162; y < chin + 5; y++) {
    for (let x = 0; x < W; x++) {
      const p = (y * W + x) * 4;
      const seam = Math.max(x < center ? leftFloor : 162, Math.min(chin, chin + 6 - Math.abs(x - center) * 1.3));
      const feather = leftFloor > 162 && x > 160 ? 3 : 5;
      const mix = Math.min(1, Math.max(0, (y - seam) / feather));
      blend(face, base, p, Math.max(mix, 1 - face[p + 3] / 255));
    }
  }
  base.copy(face, (chin + 5) * W * 4, (chin + 5) * W * 4);
  return face;
}

function span(data, y) {
  let left = 341, right = -1;
  for (let x = 0; x < 341; x++) {
    if (data[(y * 341 + x) * 4 + 3] > 127) {
      left = Math.min(left, x);
      right = x;
    }
  }
  return { width: right - left, center: (left + right) / 2, y };
}

function place(data, h, scale, x, y) {
  const offset = n => n > 0 ? "-" + Math.round(n) : "+" + Math.round(-n);
  return convert([...size(341, h), "-resize", scale * 100 + "%", "-background", "none",
    "-extent", "288x432" + offset(x) + offset(y), ...raw], data);
}

const heads = {}, actions = {};
// The forward reaches pivot at the waist. Offsets keep the lens near the resting grip.
// Each entry gives x offset, lift and the first row below the camera.
const reaches = { signs5: [-3, 5, 271], social2: [-5, 3, 266], ideas8: [1, 2, 266] };
const expression = {
  sample: [0, 6, 7, 8], photo: [0], sleep: [0, 4, 5, 6, 7, 8], signs: [6], music: [6, 7, 8], idle: cells,
};
const singleArm = {
  sample: [1, 2, 3, 4, 5], bridge: [0, 1, 3, 8], signs: cells, coffee: cells, social: cells,
  ideas: cells, sleep: [1, 2, 3], review: [0, 1, 2, 8], props: [3, 4, 5], music: [0], sketch: [0, 1, 2],
};

// Match the sleeve caps before joining two drawings. Only the outer strip
// of knit moves, leaving the collar and strap untouched.
function alignShoulder(body, side) {
  const edge = data => {
    let x = W / 2;
    while (x > 0 && x < W && data[(185 * W + x) * 4 + 3] > 127) x += side;
    return x;
  };
  const shift = edge(body) - edge(master);
  if (!shift) return;
  if (Math.abs(shift) > 12) throw new Error("Shoulder seam outside the sleeve cap");
  for (let y = 174; y < 200; y++) {
    const row = y * W * 4;
    const pixels = Buffer.from(body.subarray(row, row + W * 4));
    const amount = shift * Math.min(1, (y - 174) / 11, (200 - y) / 12);
    for (let d = 26; d < 72; d++) {
      const x = W / 2 + side * d;
      const sx = x + amount * Math.min(1, (d - 26) / 18);
      const p = row + x * 4, q = Math.floor(sx) * 4;
      pixels.copy(body, p, q, q + 4);
      blend(body, pixels, p, sx % 1, q + 4);
    }
  }
}

// Register the drawn shoulders independently of the face and stationary legs.
function register(frame, name, i) {
  if (expression[name]?.includes(i)) {
    // The nod and the tilted head put the jaw and ear below the usual seam.
    if (name === "sleep" && i === 4) return portrait(frame, master, 175, 145, 164);
    if (name === "sleep" && i === 5) return portrait(frame, master, 176, 147, 171);
    if (name === "sleep" && i === 6) return portrait(frame, master, 172, 138, 167);
    return portrait(frame, master, 168);
  }
  const lean = reaches[name + i];
  const width = { sample: 1.08, coffee: 1.12, social: 1.08, props: 1.10 }[name] ?? 1.14;
  // Feather the width correction from neck to sleeve, including any raised forearm.
  let body = Buffer.from(frame);
  for (let y = 156; y < 354; y++) {
    const ratio = 1 + (width - 1) * Math.min(1, (y - 156) / 33);
    for (let x = 0; x < W; x++) {
      const sx = W / 2 + (x - W / 2) / ratio;
      const p = (y * W + x) * 4, q = (y * W + Math.floor(sx)) * 4;
      frame.copy(body, p, q, q + 4);
      blend(body, frame, p, sx % 1, q + 4);
      if (lean && y >= lean[2] && y < 278 && x < 111) {
        // Below the camera, follow the left trouser seam down to the stationary leg.
        const coverage = Math.min(1, Math.max(0, x - 108 + (y - 274) / 3));
        body[p + 3] = Math.round(coverage * body[p + 3]);
      }
      if (lean && y >= 180 && y < 252) {
        // Keep the natural shadow under the chin, but match the lit knit to the standing frame.
        const knit = Math.max(0, Math.min(1, (30 - body[p] + body[p + 1]) / 15, (body[p] - 72) / 45));
        const light = Math.min(1, (y - 180) / 17, (252 - y) / 12) * knit * (name === "social" ? 19 : 12);
        for (let c = p; c < p + 3; c++) body[c] = Math.min(255, Math.round(body[c] + light));
      }
    }
  }
  const neutral = (name === "sample" && i <= 3) || (name === "bridge" && [0, 1, 3].includes(i))
    || (name === "photo" && i <= 3) || (name === "props" && [0, 3, 4, 5].includes(i));
  const fixedArm = !lean && singleArm[name]?.includes(i);
  if (neutral || fixedArm) alignShoulder(body, -1);
  if (neutral) {
    alignShoulder(body, 1);
    // Carry the standing collar intact down to the plain knit.
    body = join(Buffer.from(master), 183, 190, body);
  }
  // The three forward reaches need their drawn grip, sling and elbow as a unit.
  if (fixedArm) {
    // Only the watch hand moves. The opposite sleeve, hand and camera stay on the reference.
    for (let y = 184; y < 287; y++) {
      const edge = name === "sample" && i === 1 ? 188 - Math.max(0, y - 208) * 0.5
        : Math.min(146, 121 + (y - 163) * 0.43);
      for (let x = 0; x < edge; x++) {
        blend(body, master, (y * W + x) * 4, Math.min(1, (edge - x) / 7, (y - 184) / (x < 107 ? 4 : 10)));
      }
    }
  }
  return body;
}

for (const file of readdirSync("sources").filter(s => s.endsWith(".png"))) {
  const name = file.slice(0, -4);
  const sheet = convert(["sources/" + file, "-resize", "1023x1536!", ...raw]);
  // These four source sheets have a light matte with partial transparency.
  if (["ideas", "music", "sample", "signs"].includes(name)) {
    for (let p = 0; p < sheet.length; p += 4) {
      const coverage = (sheet[p + 3] - 226) / 18;
      const light = Math.min(sheet[p], sheet[p + 1], sheet[p + 2]);
      const edge = sheet[p + 3] > 246 && light < 228 ? 1 : (223 - light) / 32;
      sheet[p + 3] = Math.round(255 * Math.max(0, Math.min(1, coverage, edge)));
    }
  }
  const poses = cells.map(i => {
    const cuts = name === "stretch" ? [0, 508, 1015, 1536]
      : name === "music" ? [0, 517, 1029, 1536] : [0, 512, 1024, 1536];
    const row = Math.floor(i / 3), h = cuts[row + 1] - cuts[row];
    const data = Buffer.alloc(341 * h * 4);
    for (let y = 0; y < h; y++) {
      const offset = ((cuts[row] + y) * 3 + i % 3) * 341 * 4;
      sheet.copy(data, y * 341 * 4, offset, offset + 341 * 4);
    }
    const rows = Array.from({ length: h }, (_, y) => span(data, y)).filter(s => s.width > 5);
    const foot = rows.at(-1).y + 1;
    return { data, foot, h, top: rows[0].y, height: foot - rows[0].y };
  });
  if (["directions", "gaze", "eyes", "half", "closed", "turn"].includes(name)) {
    heads[name] = poses.map(({ data, top, h, height }, i) => {
      const neck = Array.from({ length: 55 }, (_, j) => span(data, top + Math.round(height * 0.23) + j))
        .reduce((a, b) => a.width < b.width ? a : b);
      const scale = 89 / (neck.y - top);
      const anchor = i === 7 && ["directions", "half", "closed"].includes(name) ? 166 : 163;
      return place(data, h, scale, 145 - neck.center * scale, anchor - neck.y * scale);
    });
    continue;
  }

  const height = poses.map(p => p.height).sort((a, b) => a - b)[4];
  // Calibrate to the reference head and collar, independently of the hand pose.
  const [factor, x, dy] = ({
    props: [0.89, 142, 1], coffee: [0.96, 138, 0], bridge: [0.91, 140, 1], idle: [0.97, 141, 0],
    ideas: [0.91, 140, 1], music: [0.92, 143, 0], photo: [0.91, 140, 0],
    review: [0.91, 141, 0], sample: [0.92, 142, 0], signs: [0.92, 143, 1],
    sketch: [0.87, 146, 1], sleep: [0.92, 143, 1], social: [0.94, 140, 0],
    stretch: [0.93, 144, 0], depart: [1, 0, 0],
  })[name];
  const scale = 346 / height * factor;
  const frames = poses.map(({ data, foot, h }, i) => {
    if (i === 0 && ["photo", "sample"].includes(name)) return master;
    const leg = span(data, Math.round(foot - height * (name === "props" ? 0.1 : 0.18)));
    const axis = name === "depart" ? [145, 145, 145, 145, 151, 156, 156, 156, 151][i] : x;
    const [dx, lift] = reaches[name + i] ?? [0, name === "sleep" && i === 5 ? 6 : 0];
    const pose = place(data, h, scale, axis + dx - leg.center * scale, 74 + dy - lift + (height - foot) * scale);
    if (name === "depart") return pose;
    const frame = register(pose, name, i);
    // Keep only the hand/prop outside each hip. Extending the crop lower includes a second trouser edge.
    const crop = {
      coffee: { 0: [187, 333], 1: [187, 333] }, bridge: { 0: [187, 286] },
      props: { 4: [184, 302], 5: [187, 333], 6: [187, 333] },
      music: { 0: [184, 302] }, stretch: { 1: [205, 286] },
    }[name]?.[i];
    const result = join(crop ? Buffer.from(frame) : frame, 274, 287);
    if (crop) {
      const [right, bottom] = crop;
      for (let y = 274; y < bottom; y++) {
        const row = y * W * 4;
        if (name === "stretch") frame.copy(result, row, row, row + 90 * 4);
        frame.copy(result, row + right * 4, row + right * 4, row + W * 4);
      }
    }
    return result;
  });
  actions[name] = frames;
}

const { bridge, music, props, stretch, sample, sketch } = actions;
// Remove the pale matte inside the headphones as the band crosses the neck.
const band = music[3];
for (let y = 166; y < 180; y++) {
  for (let x = 112; x < 178; x++) {
    const p = (y * W + x) * 4;
    const light = Math.min(band[p], band[p + 1], band[p + 2]);
    const coverage = Math.max(0, Math.min(1, (209 - light) / 64));
    band[p + 3] = Math.round(band[p + 3] * coverage);
    for (let c = p; c < p + 3; c++) band[c] = Math.max(0, Math.round(band[c] - 104 * (1 - coverage)));
  }
}

// A single hanging camera for the poses where both hands leave the grip.
const hanging = stretch[1];
for (const frame of [...stretch.slice(2), ...bridge.slice(4, 8), ...music.slice(1, 6),
  ...sketch.slice(3, 8), props[6], props[8]]) {
  const book = sketch.includes(frame) || frame === props[8];
  for (let y = 222; y < 283; y++) {
    for (let x = 82; x < 157; x++) {
      const edge = frame === music[1] ? Math.min(254, 247 + (x - 96) / 3)
        : frame === music[2] ? 240
        : book ? Math.min(246, 235 + Math.max(0, x - 118) * 0.75)
        : frame === props[6] || frame === stretch[2] ? Math.max(222, Math.min(237, 236 - (x - 128) * 1.35))
        : 222;
      // Follow the diagonal gap between the hanging camera and the free forearm.
      const mix = Math.min(1, (y - edge) / 4, (x + y - 326) / 3, (157 - x) / 7, (x - 82) / 5, (283 - y) / 5);
      if (mix > 0) blend(frame, hanging, (y * W + x) * 4, mix);
    }
  }
  // Only the upper edge can be occluded by the headphones or sketchbook.
  for (let y = 258; y < 272; y++) {
    const start = (y * W + 99) * 4;
    if (!frame.subarray(start, start + 32 * 4).equals(hanging.subarray(start, start + 32 * 4))) {
      throw new Error("Hanging lens shifted");
    }
  }
}

// Lift the fingers off the lens before stretching. Lower the hands with the headset still on.
stretch[0] = Buffer.from(sample[1]);
for (let y = 169; y < 283; y++) {
  for (let x = 0; x < 148; x++) {
    blend(stretch[0], props[6], (y * W + x) * 4, Math.min(1, (y - 169) / 8, (148 - x) / 6));
  }
}
props[7] = join(Buffer.from(music[6]), 164, 169, stretch[2]);

// Stay inside the jeans when returning to the standing legs. The lowered wrist and props
// need the original longer crop. Raised hands leave the right pocket fully visible.
for (const [name, poses] of Object.entries({
  signs: [0, 1, 2, 3, 4, 5, 7, 8], ideas: cells, sample: [3, 4, 5], sleep: [1, 2, 3],
  social: [0, 1, 2, 3, 4, 5, 7, 8], bridge: [1, 4, 5, 6, 8], review: cells.slice(0, 8),
  sketch: [2, 3, 4, 5, 6, 7], music: [2, 3, 4, 5], stretch: [2, 3, 4, 5, 6, 7], props: [0, 1, 2, 7, 8],
  photo: cells.slice(1),
})) {
  for (const i of poses) {
    const body = actions[name][i];
    // Match the outer hip before blending. Never crossfade two different silhouettes.
    const row = 258 * W;
    let edge = 179;
    while (edge < 191 && body[(row + edge + 1) * 4 + 3] > 127) edge++;
    const shift = edge - 179;
    const leftSeam = body[(276 * W + 100) * 4 + 3] > 127 ? 277 : 271;
    // With two hands under the camera the fingers continue past the lens.
    const cradle = (name === "photo" && i <= 2) || (name === "review" && [4, 6].includes(i));
    for (let y = 236; y < 286; y++) {
      for (let x = 0; x < W; x++) {
        const p = (y * W + x) * 4;
        if (shift && x > 153 && x < 198 && y < 264) {
          const sx = shift * Math.min(1, (y - 236) / 19, (x - 153) / 22, (198 - x) / 10);
          const q = p + Math.floor(sx) * 4;
          body.copy(body, p, q, q + 4);
          blend(body, body, p, sx % 1, q + 4);
        }
        const seam = cradle ? Math.max(258, Math.min(leftSeam, 438 - x)) : x < 146 ? leftSeam : 258;
        if (y > seam) blend(body, sample[2], p, Math.min(1, (y - seam) / 6));
      }
    }
  }
}
// These close-ups stop at mid-thigh. Register by the camera and collar instead of the shoes.
function closeUp(name, rect, scale, x, y) {
  return convert([`details/${name}.png`, "-crop", rect, "+repage", "-resize", scale * 100 + "%",
    "-background", "none", "-extent", `288x432-${x}-${y}`, ...raw]);
}

actions.lean = [
  [60, 58], [59, 58], [57, 58],
  [60, 59], [59, 59], [57, 59],
  [61, 55], [67, 56], [63, 56],
].map(([x, y], i) => {
  const left = [0, 341, 682, 0, 341, 682, 0, 360, 692][i];
  const width = i === 6 ? 360 : i === 7 || i === 8 ? 332 : 341;
  const frame = closeUp("lean", `${width}x512+${left}+${Math.floor(i / 3) * 512}`, 0.49, x, y);
  // Keep the camera and watch hand clear of the seam against the standing jeans.
  const shift = [3, 6, 8, 4, 6, 8, 8, 4, 1][i];
  const body = join(Buffer.from(frame), 270, 276, sample[2]);
  // Ease into the deeper V of the close-up at the neck only. Keep the
  // chin, fingers, buckle and shoulder line on their drawn trajectories.
  const lift = [4, 4, 3, 4, 3, 2, 0, 4, 6][i];
  for (let y = 168; y < 196; y++) {
    for (let x = 108; x < 167; x++) {
      const p = (y * W + x) * 4;
      const weight = Math.min(1, (x - 108) / 18, (167 - x) / 13, (y - 168) / 10, (196 - y) / 10);
      const dy = lift * weight, q = p + Math.floor(dy) * W * 4;
      frame.copy(body, p, q, q + 4);
      blend(body, frame, p, dy % 1, q + W * 4);
    }
  }
  for (let y = 234; y < 276; y++) {
    for (let x = 150; x < 200; x++) {
      const p = (y * W + x) * 4;
      const sx = shift * Math.min(1, (y - 234) / 20, (x - 150) / 26, (200 - x) / 10);
      const q = p + Math.floor(sx) * 4;
      frame.copy(body, p, q, q + 4);
      blend(body, frame, p, sx % 1, q + 4);
      if (y > 258) blend(body, sample[2], p, Math.min(1, (y - 258) / 7));
    }
  }
  return body;
});

actions.cup = Array.from({ length: 8 }, (_, i) => {
  const left = [0, 443, 887, 1330][i % 4];
  const frame = closeUp("cup", `443x443+${left}+${i < 4 ? 0 : 444}`, 0.55, i < 2 ? 13 : 19, 73);
  const pose = Buffer.from(sample[2]);
  // Only the drink and fingers extend below the shirt. Keep the thigh contour fixed.
  const bottom = [308, 315, 309, 294, 284, 273, 264, 260][i];
  const seam = [178, 177, 175, 159, 155, 147, 142, 142][i];
  for (let y = 178; y < bottom; y++) {
    // Anchor the sleeve even while the low cup is partly behind the jeans.
    const shift = i < 2 ? 6 * Math.max(0, Math.min(1, (265 - y) / 47)) : 0;
    for (let x = W - 1; x >= 135; x--) {
      const edge = y < 210 ? 150 - (y - 166) / 3 : 136;
      // Just the straw crosses the collar before the lid reaches the chin.
      const straw = i === 7 && x >= 150 && x <= 153;
      const reveal = straw ? (y - 178) / 2 : (y - 183) / 7;
      let mix = Math.min(1, reveal, (x - edge) / 5, Math.max((x - seam) / 3, (263 - y) / 6));
      if (mix <= 0) continue;
      const p = (y * W + x) * 4;
      if (y >= 254 && x <= 190) {
        if (i < 2 && pose[p + 3] > 127) continue;
        // Mask cool blue denim below the cup, leaving the black watch above it intact.
        if (i >= 2 && y > [0, 0, 279, 265, 260, 257, 254, 254][i]) {
          mix *= Math.max(0, Math.min(1, (frame[p] - frame[p + 2] + 9) / 18)) * frame[p + 3] / 255;
        }
      }
      if (shift) {
        const q = p - Math.floor(shift) * 4;
        frame.copy(frame, p, q, q + 4);
        blend(frame, frame, p, shift % 1, q - 4);
      }
      blend(pose, frame, p, mix);
    }
  }
  return pose;
});
actions.cup.push(join(Buffer.from(master), 149, 154, actions.coffee[4]));

// A small downward glance while both hands still support the camera at belt height.
actions.review[3] = portrait(Buffer.from(heads.eyes[7]), actions.photo[2], 166);
actions.review[7] = portrait(Buffer.from(actions.review[4]), actions.photo[2], 172);


// The master shows a hand inside the pocket. Use the exposed jeans from the
// open-hand drawing below the shirt hem, keeping the buckle and knit above it.
const standing = join(Buffer.from(master), 246, 251, sample[2]);
for (let y = 215; y < 251; y++) {
  const edge = y < 219 ? 177 : y < 225 ? 179 : 180;
  standing.fill(0, (y * W + edge) * 4, (y + 1) * W * 4);
}

// Share the standing shirt only where it is visible. The foreground bounds
// (left, top, bottom) protect the watch hand, camera and props crossing it.
function pinShirt(frame, [left = 170, top = 0, bottom = 0] = []) {
  // Stay below both collar points, including the poses with a tilted head.
  for (let y = 181; y < 279; y++) {
    const overlap = Math.min(1, Math.max(0, Math.min(y - top, bottom - y) / 6));
    const clearance = Math.max(top - y, y - bottom);
    const hip = Math.min(1, Math.max(0, Math.min((y - 215) / 9, clearance / 8)));
    let edge = 171;
    if (y >= 215 && !overlap) {
      // Stop at the air gap between hip and arm. When the elbow covers
      // that gap, retain the original contour and its contact shadow.
      let gap = 168;
      while (gap < 186 && frame[(y * W + gap) * 4 + 3] > 100) gap++;
      if (gap < 186) edge = Math.max(177, gap + 2);
    }
    for (let x = 128; x < edge; x++) {
      const p = (y * W + x) * 4;
      const torso = Math.min(1, (171 - x) / 7);
      const mask = Math.min(1, Math.max(0, (x - left) / 6));
      const mix = Math.min(1, (x - 128) / 9, (y - 181) / 5, Math.max(torso, hip)) * (1 - overlap * mask);
      if (mix > 0 && (x <= 164 || y >= 215 || (standing[p + 3] > 245 && frame[p + 3] > 245))) {
        blend(frame, standing, p, mix);
      }
    }
  }
}
pinShirt(sample[1], [165, 244, 281]);
pinShirt(sample[2], [165, 189, 230]);
pinShirt(sample[3], [163, 181, 217]);
pinShirt(bridge[0], [174, 260, 290]);
pinShirt(bridge[1], [160, 190, 220]);
pinShirt(props[3], [172, 234, 272]);
pinShirt(stretch[0], [165, 244, 281]);
pinShirt(music[0], [172, 254, 295]);
pinShirt(actions.ideas[6], [165, 218, 256]);
// Reveal the hem behind the spread fingers halfway out of the pocket.
for (let y = 236; y < 257; y++) {
  for (let x = 165; x < 180; x++) {
    const p = (y * W + x) * 4;
    const hand = actions.ideas[6];
    const skin = Math.max(0, Math.min(1, (hand[p] - hand[p + 1] - 22) / 27));
    blend(hand, standing, p, 1 - skin);
  }
}
bridge[2] = join(Buffer.from(master), 183, 190, actions.ideas[6]);

for (const frame of [sample[4], sample[5], bridge[8], ...actions.signs.slice(0, 3),
  ...actions.signs.slice(7), ...actions.social.slice(0, 2), ...actions.social.slice(7),
  actions.ideas[4], actions.ideas[5], actions.sleep[3]]) pinShirt(frame);
for (const frame of [...actions.ideas.slice(0, 4), actions.sleep[1], actions.sleep[2]]) {
  pinShirt(frame, [122, 160, 244]);
}
pinShirt(actions.signs[3], [156, 180, 231]);
pinShirt(actions.signs[4], [163, 155, 217]);
pinShirt(actions.social[3], [144, 208, 252]);
pinShirt(actions.social[4], [130, 196, 242]);
pinShirt(actions.social[5], [130, 196, 242]);
pinShirt(actions.social[6], [155, 243, 282]);
pinShirt(actions.review[0], [141, 180, 226]);
pinShirt(actions.review[1], [153, 180, 229]);
pinShirt(actions.review[2], [160, 170, 215]);
pinShirt(actions.photo[1], [122, 227, 279]);
for (const frame of [actions.photo[2], actions.review[3], actions.review[7]]) {
  pinShirt(frame, [122, 218, 279]);
}
const cupBounds = [
  [], [], [175, 245, 314], [157, 227, 296], [152, 216, 286], [147, 205, 274],
  [137, 191, 254], [132, 170, 238], [133, 148, 228],
];
actions.cup.forEach((frame, i) => pinShirt(frame, cupBounds[i]));

// A single-arm gesture has no gaps between the camera shoulder and neck.
// Catch a second outline from the standing sleeve before WebP encoding.
for (const [name, poses] of Object.entries(singleArm)) {
  for (const i of poses) {
    const frame = actions[name][i];
    for (let y = 168; y <= 181; y++) {
      let inside = false;
      for (let x = 108; x <= 144; x++) {
        const opaque = frame[(y * W + x) * 4 + 3] > 127;
        if (inside && !opaque) throw new Error(`Shoulder gap in ${name}[${i}] at ${x},${y}`);
        inside = opaque;
      }
    }
  }
}

// The collar stays on the standing drawing until a hand or straw crosses it.
for (const frame of [...sample.slice(1, 4), ...bridge.slice(0, 3), props[3],
  actions.photo[1], actions.photo[2], ...actions.cup.slice(0, 7)]) {
  for (let y = 163; y <= 181; y++) {
    const p = (y * W + 116) * 4;
    if (!frame.subarray(p, p + 55 * 4).equals(master.subarray(p, p + 55 * 4))) {
      throw new Error("Standing collar shifted during arm lift");
    }
  }
}

// The raised arm must not drag the buckle or hem out of place.
for (const frame of [sample[1], sample[2], bridge[0], bridge[2], props[3], actions.social[0], actions.signs[1]]) {
  for (let y = 186; y < 246; y++) {
    const p = (y * W + 138) * 4;
    if (!frame.subarray(p, p + 26 * 4).equals(master.subarray(p, p + 26 * 4))) {
      throw new Error("Standing shirt shifted during pocket transition");
    }
  }
}

for (const [name, frames] of Object.entries(actions)) pack(name, frames);

// A one-pixel shoulder lift leaves the collar, arms and camera in place.
function breathe(dy) {
  const body = Buffer.from(master);
  for (let y = 166; y < 208; y++) {
    for (let x = 0; x < W; x++) {
      const p = (y * W + x) * 4;
      const mix = Math.max(0, Math.min(1, (Math.abs(x - 145) - 21) / 13, (208 - y) / 16));
      blend(body, master, p, mix, p + dy * W * 4);
    }
  }
  return body;
}

const inhale = breathe(1), exhale = breathe(-1);
for (const name of ["directions", "gaze", "half", "closed", "turn", "inhale", "exhale"]) {
  pack(name, cells.map(i => {
    const shoulders = name === "inhale" ? inhale : name === "exhale" ? exhale : master;
    const source = name === "gaze" ? (i >= 6 ? heads.eyes : heads.gaze) : name === "turn" ? heads.turn : heads.directions;
    const face = Buffer.from(i === 4 ? master : source[i]);
    // Keep the original hair and silhouette while replacing the expression behind the glasses.
    if (name === "half" || name === "closed") {
      const eye = [114, 115, 114, 124, 126, 124, 135, 140, 135][i];
      const blink = heads[name][i];
      const bottom = eye + (i === 4 ? 9 : 14);
      for (let p = (eye - 13) * W * 4; p < bottom * W * 4; p += 4) {
        if (face[p + 3] > 225 && blink[p + 3] > 222) blink.copy(face, p, p, p + 3);
      }
    }
    if (source === heads.directions && i >= 6) {
      return portrait(face, shoulders, i === 7 ? 179 : 176, 145 + (i - 7) * 4);
    }
    return portrait(face, shoulders, 166);
  }));
}

import { useEffect, useRef } from "react";
import studioUrl from "../../../../design/mascots/characters/memocard-devin-rig/studio.webp";
import handsUrl from "../../../../design/mascots/characters/memocard-devin-rig/hands.webp";
import marksUrl from "../../mascot-fixtures/memocard-zhixing-marks.webp";
import { createHead } from "./devinHead";
import { axis, performanceTrack, pulse } from "./devinMotion";
import { drawProps } from "./devinProps";

function run(canvas: HTMLCanvasElement, studio: HTMLImageElement, hands: HTMLImageElement, marks: HTMLImageElement) {
  const button = canvas.parentElement!;
  const ctx = canvas.getContext("2d")!;
  ctx.setTransform(3, 0, 0, 3, 0, 0);
  const head = createHead(studio);
  const lookX = axis(42), lookY = axis(42), turn = axis(15), nod = axis(16), tilt = axis(10);
  const media = matchMedia("(prefers-reduced-motion: reduce)");
  let pointer: PointerEvent | undefined;
  let x = 0, y = 0;
  function aim() {
    if (!pointer) { x = y = 0; return; }
    const box = canvas.getBoundingClientRect();
    const dx = pointer.clientX - box.left - box.width / 2, dy = pointer.clientY - box.top - box.height / 2;
    const distance = Math.hypot(dx, dy);
    const amount = Math.min(1, Math.max(0, (distance - 32) / 165)) / Math.max(1, distance);
    x = dx * amount;
    y = dy * amount;
  }
  function move(event: PointerEvent) {
    if (event.pointerType === "touch") return;
    pointer = event;
    aim();
  }
  function reset() { pointer = undefined; aim(); }

  const origin = performance.now();
  let track = performanceTrack(origin);
  let last = origin, nextBlink = origin + 2900, frame = 0, timer = 0;
  function draw(now: number) {
    const reduced = media.matches;
    const dt = reduced ? undefined : Math.min(0.06, Math.max(0, now - last) / 1000);
    last = now;
    const beat = track.sample(now, !x && !y, reduced);
    const { action, t, weight, lift, focus, gesture } = beat;
    const data = button.parentElement!.dataset;
    if (data.gesture !== gesture) {
      if (gesture) data.gesture = gesture;
      else delete data.gesture;
    }
    const pulseAt = (start: number, peak: number, hold: number, end: number) => weight * pulse(t, start, peak, hold, end);
    const breathe = reduced ? 0 : Math.sin((now - origin) / 660);
    const sip = action === "coffee" ? pulseAt(300, 520, 875, 1110) : 0;
    const push = action === "glasses" ? pulseAt(330, 495, 560, 860) : 0;
    const think = action === "idea" ? pulseAt(0, 242, 470, 725) : 0;
    const aha = action === "idea" ? pulseAt(515, 748, 1010, 1390) : 0;
    const doze = action === "sleep" ? pulseAt(310, 875, 1780, 2040) : 0;
    const wake = action === "sleep" ? pulseAt(1790, 2050, 2160, 2490) : 0;
    const yawn = action === "sleep" ? pulseAt(0, 240, 355, 590) : 0;
    const camera = action === "photo" ? lift : 0;
    const pose = action === "heart" || action === "peace" ? lift : 0;
    const bob = breathe * 0.42 + 4 * doze - 2.4 * (wake + aha) + camera * 1.2 + (camera ? pulseAt(478, 532, 555, 663) : 0);
    const tx = (1 - focus) * x, ty = (1 - focus) * y;
    const blink = reduced ? 0 : pulse(now - nextBlink, 0, 65, 90, 204);
    if (now > nextBlink + 205) nextBlink = now + 2800 + Math.random() * 2200;
    ctx.clearRect(0, 0, 180, 180);
    ctx.drawImage(studio, 625, 222, 629, 334, 20, 93 + breathe * 0.55, 140, 74);
    head(ctx, {
      yaw: turn(tx, dt) * 0.33 - 0.08 * think - 0.06 * doze,
      pitch: nod(ty, dt) * 0.21 + camera * 0.045 + 0.09 * sip + 0.14 * doze - 0.08 * (aha + yawn + wake),
      roll: tilt(tx, dt) * 0.052 - camera * 0.054 + pose * 0.11 + think * 0.065 - doze * 0.18,
      bob, eyeX: lookX(tx, dt) - think * 0.85, eyeY: lookY(ty, dt) - think * 0.9 + 0.78 * sip,
      blink: Math.max(beat.blink, blink, sip, doze, yawn * 0.9, push * 0.6),
      wink: Math.max(camera, pose * pulseAt(360, 492, 675, 884)),
      smile: pose + aha - (sip + think + doze + yawn) * 0.85 + (action === "photo" ? pulseAt(680, 1020, 1140, 1400) : 0),
      brow: camera + aha + wake + push - 0.5 * think, push, yawn,
    });
    drawProps(ctx, studio, hands, marks, beat, bob, push);
    if (!reduced) frame = requestAnimationFrame(draw);
  }

  function click() {
    const now = performance.now();
    track.tap(now, media.matches);
    if (media.matches) {
      draw(now);
      clearTimeout(timer);
      timer = window.setTimeout(() => draw(performance.now()), 1060);
    }
  }
  function restart() {
    cancelAnimationFrame(frame);
    clearTimeout(timer);
    track = performanceTrack(performance.now());
    draw(performance.now());
  }
  const observer = new IntersectionObserver(([entry]) => {
    if (entry.isIntersecting) restart();
    else cancelAnimationFrame(frame);
  });
  observer.observe(canvas);
  media.addEventListener("change", restart);
  window.addEventListener("pointermove", move);
  window.addEventListener("scroll", aim);
  window.addEventListener("blur", reset);
  document.addEventListener("pointerleave", reset);
  button.addEventListener("click", click);
  return () => {
    observer.disconnect();
    clearTimeout(timer);
    cancelAnimationFrame(frame);
    media.removeEventListener("change", restart);
    window.removeEventListener("pointermove", move);
    window.removeEventListener("scroll", aim);
    window.removeEventListener("blur", reset);
    document.removeEventListener("pointerleave", reset);
    button.removeEventListener("click", click);
  };
}

export function Devin({ label }: { label: string }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const studio = new Image(), hands = new Image(), marks = new Image();
    studio.src = studioUrl;
    hands.src = handsUrl;
    marks.src = marksUrl;
    let stop: (() => void) | undefined;
    let active = true;
    Promise.all([studio.decode(), hands.decode(), marks.decode()]).then(() => {
      if (active && canvas.current) stop = run(canvas.current, studio, hands, marks);
    });
    return () => { active = false; stop?.(); };
  }, []);
  return <div data-mascot="memocard-zhixing-portrait">
    <button type="button" aria-label={`Boop the ${label}`} className="block cursor-pointer rounded-element outline-none focus-visible:focus-ring">
      <canvas aria-hidden="true" ref={canvas} width={540} height={540} style={{ width: 180, height: 180, maskImage: "linear-gradient(black 72.5%, transparent 81.67%)" }} />
    </button>
  </div>;
}

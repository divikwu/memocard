import { useEffect, useRef, useState } from "react";
import directions from "../../mascot-fixtures/memocard-devin-v3-directions.webp";
import gaze from "../../mascot-fixtures/memocard-devin-v3-gaze.webp";
import half from "../../mascot-fixtures/memocard-devin-v3-half.webp";
import closed from "../../mascot-fixtures/memocard-devin-v3-closed.webp";
import type { Clip, Frame } from "./DevinPortrait";
import { actions, breath, rests } from "./devinV3Clips";
import { EmoteMark } from "./Zhixing";

const clicks = Object.values(actions);
const clockwise = [5, 8, 7, 6, 3, 0, 1, 2];
const front: Frame = [4, 0, undefined, directions];
const sheets = new Set([directions, gaze, half, closed]);
for (const clip of [...clicks, breath]) {
  for (const frame of clip.frames) sheets.add(frame[3] ?? clip.sheet);
}
const tapWindow = 185;

// Soften the exposure step between separately drawn sheets, keeping the blush and shadows.
function exposure(sheet: string, cell: number) {
  if (sheet === actions.sip.sheet || sheet === actions.sleep.sheet) return "brightness(1.023)";
  if ((sheet === half || sheet === closed) && cell >= 6) return "brightness(1.02)";
  if (sheet === closed && cell === 4) return "brightness(0.99)";
}

export function DevinV3({ label }: { label: string }) {
  const button = useRef<HTMLButtonElement>(null);
  const [[cell, duration, mark, sheet], show] = useState<Frame>(front);

  useEffect(() => {
    const element = button.current!;
    const reduced = matchMedia("(prefers-reduced-motion: reduce)");
    let timer: number, blinkTimer: number, idleTimer: number, taps: number | undefined;
    let target = 4, next = 0, index = 0, idle = false;
    let playing: Clip | undefined;
    let recent: Clip[] = [];
    let pointer: PointerEvent | undefined;

    function follow(lead = true) {
      clearTimeout(timer);
      const sameDirection = playing?.sheet === half && playing.frames[0][0] === target;
      if (playing && playing.sheet !== half && !reduced.matches) scheduleBlink();
      playing = undefined;
      // Keep the last lowering pose on screen until the selected action takes over.
      if (taps !== undefined) return;
      if (lead && target !== 4 && !sameDirection && !reduced.matches) {
        show([target, 100, undefined, gaze]);
        timer = window.setTimeout(() => show([target, 0, undefined, directions]), 100);
      } else show([target, 0, undefined, directions]);
    }

    function play(clip: Clip, resting = false) {
      clearTimeout(timer);
      playing = clip;
      idle = resting;
      function step(i: number) {
        const frame = clip.frames[i];
        if (!frame) return follow();
        index = i;
        const [tile, ms, symbol, atlas] = frame;
        show([tile, ms, symbol, atlas ?? clip.sheet]);
        timer = reduced.matches ? window.setTimeout(follow, 900) : window.setTimeout(() => step(i + 1), ms);
      }
      step(reduced.matches ? clip.peak : 0);
    }

    // Retrace an unfinished lift or take the remaining lowering poses, never replay the peak.
    function release() {
      if (!playing) return;
      const { frames, peak, sheet } = playing;
      const poses = index < peak ? frames.slice(0, index + 1).reverse() : frames.slice(index);
      // Two visits to the same pose enclose a complete beat (wave, laugh, yawn).
      // Skip that beat instead of playing it again on the way back.
      const path: Frame[] = [];
      for (const pose of poses) {
        const repeat = path.findIndex(f => f[0] === pose[0] && f[3] === pose[3]);
        if (repeat >= 0) path.length = repeat;
        path.push(pose);
      }
      path.shift();
      if (!path.length) return follow();
      const last = path.length - 1;
      const steps = last < 3 ? path : [path[0], path[Math.round(last / 2)], path[last]];
      play({ sheet, peak: 0, frames: steps.map(([tile,,, atlas]) => [tile, 60, undefined, atlas]) });
    }

    function click() {
      const clip = clicks[next];
      next = (next + 1) % clicks.length;
      scheduleIdle();
      if (reduced.matches) return play(clip);
      const firstTap = taps === undefined;
      clearTimeout(taps);
      taps = window.setTimeout(() => {
        taps = undefined;
        play(clip);
      }, tapWindow);
      if (!firstTap) {
        if (!playing) show(front);
        return;
      }
      if (playing) return release();
      // Open directly into the action. Only a longer burst needs a neutral hold.
      play({ sheet: half, peak: 1, frames: [
        [target, 45], [4, 65, undefined, closed], [4, tapWindow - 110],
      ] });
    }

    function aim() {
      if (!pointer) return;
      const box = element.getBoundingClientRect();
      const x = pointer.clientX - box.left - box.width / 2;
      const y = pointer.clientY - box.top - box.height / 2;
      const angle = Math.atan2(y, x);
      const delta = angle - clockwise.indexOf(target) * Math.PI / 4;
      const radius = Math.hypot(x, y);
      const centered = radius < (target === 4 ? 70 : 62);
      if (!centered && target !== 4 && Math.cos(delta) > Math.cos(Math.PI / 8 + 0.12)) return;
      const direction = centered ? 4 : clockwise[(Math.round(angle * 4 / Math.PI) + 8) % 8];
      if (target === direction) return;
      // Adjacent turns stay on the turned head instead of flashing the front view.
      const lead = target === 4 || Math.cos(delta) < 0;
      target = direction;
      if (!playing && taps === undefined) follow(lead);
    }

    function move(event: PointerEvent) {
      if (event.pointerType === "touch") return;
      pointer = event;
      scheduleIdle();
      if (playing && idle) release();
      aim();
    }

    function scheduleBlink() {
      clearTimeout(blinkTimer);
      blinkTimer = window.setTimeout(() => {
        if (!playing && taps === undefined && !reduced.matches) {
          const frames: Frame[] = [[target, 55], [target, 80, undefined, closed], [target, 60]];
          if (Math.random() > 0.9) frames.push([target, 145, undefined, directions], ...frames);
          play({ sheet: half, peak: 1, frames });
        }
        scheduleBlink();
      }, 3000 + Math.random() * 4000);
    }

    function scheduleIdle(light = true) {
      clearTimeout(idleTimer);
      if (reduced.matches) return;
      idleTimer = window.setTimeout(() => {
        if (!playing && taps === undefined && !reduced.matches) {
          const choices = rests.filter(c => !recent.includes(c));
          const clip = light ? breath : choices[Math.floor(Math.random() * choices.length)];
          if (!light) recent = [clip, ...recent.slice(0, 1)];
          play(clip, true);
        }
        scheduleIdle(!light);
      }, light ? 5200 + Math.random() * 4000 : 7200 + Math.random() * 7000);
    }

    function resetMotion() {
      clearTimeout(taps);
      taps = undefined;
      idle = false;
      follow(false);
      clearTimeout(blinkTimer);
      if (!reduced.matches) scheduleBlink();
      scheduleIdle();
    }

    resetMotion();
    reduced.addEventListener("change", resetMotion);
    element.addEventListener("click", click);
    window.addEventListener("pointermove", move);
    window.addEventListener("scroll", aim);
    return () => {
      reduced.removeEventListener("change", resetMotion);
      element.removeEventListener("click", click);
      window.removeEventListener("pointermove", move);
      window.removeEventListener("scroll", aim);
      for (const id of [timer, taps, blinkTimer, idleTimer]) clearTimeout(id);
    };
  }, []);

  return <button type="button" ref={button} aria-label={label} data-mascot="memocard-devin-v3-portrait"
    className="devin-portrait relative block cursor-pointer rounded-element outline-none focus-visible:focus-ring"
    style={{ width: 180, height: 180 }}>
    {Array.from(sheets, url => <span key={url} aria-hidden="true" className="pointer-events-none absolute inset-0"
      style={{ backgroundImage: `url(${url})`, backgroundSize: "300% 300%",
        visibility: sheet === url ? "visible" : "hidden",
        filter: sheet === url ? exposure(url, cell) : undefined,
        backgroundPosition: sheet === url ? `${cell % 3 * 50}% ${Math.floor(cell / 3) * 50}%` : undefined }} />)}
    {mark && <span aria-hidden="true" className="zhixing-mark" style={{ animationDuration: `${duration}ms` }}>
      <EmoteMark name={mark} portrait />
    </span>}
  </button>;
}

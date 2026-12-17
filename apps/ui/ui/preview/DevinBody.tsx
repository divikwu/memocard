import { useEffect, useRef, useState } from "react";
import { bodyActions, chibiActions, type Pose, type Sequence } from "./devinBodyClips";
import { EmoteMark } from "./Zhixing";

const atlases = Object.entries(import.meta.glob<string>([
  "../../mascot-fixtures/memocard-devin-v3-body-*.webp",
  "../../mascot-fixtures/memocard-devin-q-*.webp",
], { eager: true, import: "default" }));

function sheetsFor(id: string) {
  const prefix = `../../mascot-fixtures/${id}-`;
  return atlases.filter(([path]) => path.startsWith(prefix))
    .map(([path, url]) => ({ name: path.slice(prefix.length, -".webp".length), url }));
}

const originalSheets = sheetsFor("memocard-devin-v3-body");
const chibiSheets = sheetsFor("memocard-devin-q");
const clockwise = [5, 8, 7, 6, 3, 0, 1, 2];
const front: Pose = ["directions", 4, 0];
const tapWindow = 185;

function returnPath(clip: Sequence, index: number, chibi: boolean) {
  // Reverse an incomplete reach. After contact, follow the actual put-away poses.
  const poses = index < clip.peak ? clip.frames.slice(0, index + 1).reverse() : clip.frames.slice(index);
  const path: Pose[] = [];
  for (const [sheet, cell] of poses) {
    const repeat = path.findIndex(p => p[0] === sheet && p[1] === cell);
    if (repeat >= 0) path.length = repeat;
    path.push([sheet, cell, chibi ? 45 : 60]);
  }
  if (chibi) {
    // Rewinding a reach ends with the hand outside the pocket. Settle before the next clip.
    const [sheet, cell] = path[path.length - 1];
    if (sheet !== "sample" || cell !== 0) path.push(["sample", 0, 45]);
    return path.slice(1);
  }
  return path.slice(1).filter((_, i) => path.length <= 6 || i % 2 === 0 || i === path.length - 2);
}

export function DevinBody({ label, chibi = false }: { label: string; chibi?: boolean }) {
  const sheets = chibi ? chibiSheets : originalSheets;
  const button = useRef<HTMLButtonElement>(null);
  const [[sheet, cell, duration, mark], show] = useState<Pose>(front);
  useEffect(() => {
    const element = button.current!;
    const actions = chibi ? chibiActions : bodyActions;
    const rests = actions.filter(a => ["sip", "push", "sleep", "think", "review", "strap", "watch", "stretch", "sketch"].includes(a.name));
    const reduced = matchMedia("(prefers-reduced-motion: reduce)");
    let pointer: PointerEvent | undefined;
    let target = 4, next = 0, index = 0;
    let timer: number, blinkTimer: number, idleTimer: number, lifeTimer: number;
    let taps: number | undefined, pending: Sequence | undefined, playing: Sequence | undefined;
    let phase: "follow" | "turn" | "blink" | "breath" | "idle" | "action" | "release" = "follow";
    let recent: Sequence[] = [];

    function run(frames: Pose[], done: () => void) {
      clearTimeout(timer);
      function step(i: number) {
        if (!frames[i]) return done();
        index = i;
        show(frames[i]);
        timer = window.setTimeout(() => step(i + 1), frames[i][2]);
      }
      step(0);
    }

    function follow(lead = true) {
      if (lead && target !== 4 && !reduced.matches) {
        phase = "turn";
        run([["gaze", target, 100], ["turn", target, 70]], () => follow(false));
      } else {
        clearTimeout(timer);
        phase = "follow";
        show(["directions", target, 0]);
      }
    }

    function finish() {
      const endedAction = phase === "action";
      playing = undefined;
      phase = "follow";
      if (pending) {
        if (taps === undefined) play(pending);
        else show(front);
        return;
      }
      follow();
      scheduleBlink();
      if (endedAction) scheduleIdle();
    }

    function play(clip: Sequence, idle = false) {
      pending = undefined;
      playing = clip;
      phase = idle ? "idle" : "action";
      if (reduced.matches) {
        clearTimeout(timer);
        show(clip.frames[clip.peak]);
        timer = window.setTimeout(finish, 900);
      } else run(clip.frames, finish);
    }

    function release() {
      const path = playing ? returnPath(playing, index, chibi) : [];
      phase = "release";
      playing = undefined;
      run(path, finish);
    }

    function click() {
      pending = actions[next];
      next = (next + 1) % actions.length;
      scheduleIdle();
      if (reduced.matches) return play(pending);
      const first = taps === undefined;
      clearTimeout(taps);
      taps = window.setTimeout(() => {
        taps = undefined;
        if (pending && phase !== "release") play(pending);
      }, tapWindow);
      if (!first || phase === "release") return;
      if (playing) return release();
      phase = "blink";
      const entry: Pose = chibi && target !== 4 ? ["turn", target, 45] : ["half", target, 45];
      run([entry, ["closed", 4, 65], ["half", 4, 75]], () => {
        if (taps !== undefined) show(front);
      });
    }

    function aim() {
      if (!pointer) return;
      const box = element.getBoundingClientRect();
      const x = pointer.clientX - box.left - box.width / 2;
      const y = pointer.clientY - box.top - box.height * (chibi ? 0.29 : 0.255);
      const angle = Math.atan2(y, x);
      const delta = angle - clockwise.indexOf(target) * Math.PI / 4;
      const center = Math.hypot(x, y) < (target === 4 ? 30 : 24);
      if (!center && target !== 4 && Math.cos(delta) > Math.cos(Math.PI / 8 + 0.12)) return;
      const direction = center ? 4 : clockwise[(Math.round(angle * 4 / Math.PI) + 8) % 8];
      if (target === direction) return;
      const previous = target;
      const lead = target === 4 || Math.cos(delta) < 0;
      target = direction;
      // A new target can redirect a turn, but idle blinks and breathing must wait.
      if ((phase !== "follow" && phase !== "turn" && phase !== "breath") || pending) return;
      if (chibi && center && !reduced.matches) {
        phase = "turn";
        run([["turn", previous, 70]], () => follow(false));
      } else follow(lead);
    }

    function move(event: PointerEvent) {
      if (event.pointerType === "touch") return;
      pointer = event;
      aim();
      if (phase === "idle") release();
      scheduleIdle();
    }

    function scheduleBlink() {
      clearTimeout(blinkTimer);
      if (reduced.matches) return;
      blinkTimer = window.setTimeout(() => {
        if (phase === "follow" && !pending) {
          const dir = target;
          const frames: Pose[] = [["half", dir, 55], ["closed", dir, 80], ["half", dir, 60]];
          if (Math.random() > 0.9) frames.push(["directions", dir, 145], ...frames);
          phase = "blink";
          run(frames, () => follow(dir !== target));
        }
        scheduleBlink();
      }, 3000 + Math.random() * 4000);
    }

    function scheduleIdle() {
      clearTimeout(idleTimer);
      clearTimeout(lifeTimer);
      if (reduced.matches) return;
      const start = performance.now();
      let glance = 6000 + Math.random() * 6000;
      let shift = 10000 + Math.random() * 8000;
      function light() {
        if (phase === "follow" && !pending) {
          phase = "idle";
          const elapsed = performance.now() - start;
          if (elapsed >= shift) {
            shift = elapsed + 10000 + Math.random() * 8000;
            run([["idle", 4, 290], ["idle", 5, 760], ["idle", 4, 320], ["idle", 6, 290]], finish);
          } else if (elapsed >= glance) {
            glance = elapsed + 6000 + Math.random() * 6000;
            const dir = target === 5 ? 3 : 5;
            run([["gaze", dir, 110], ["directions", dir, 580]], finish);
          } else {
            if (chibi) phase = "breath";
            run([["exhale", target, 400], ["inhale", target, 520], ["exhale", target, 380]], () => follow(false));
          }
        }
        idleTimer = window.setTimeout(light, 3400);
      }
      idleTimer = window.setTimeout(light, 1400);
      function life() {
        if (phase !== "follow" || pending) {
          lifeTimer = window.setTimeout(life, 600);
          return;
        }
        const choices = rests.filter(c => !recent.includes(c));
        const chosen = choices[Math.floor(Math.random() * choices.length)];
        recent = [chosen, ...recent.slice(0, 1)];
        play(chosen, true);
        scheduleIdle();
      }
      lifeTimer = window.setTimeout(life, 18000 + Math.random() * 17000);
    }

    function resetMotion() {
      clearTimeout(taps);
      taps = undefined;
      pending = undefined;
      playing = undefined;
      follow(false);
      scheduleBlink();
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
      for (const id of [timer, blinkTimer, idleTimer, lifeTimer, taps]) clearTimeout(id);
    };
  }, [chibi]);

  return <button type="button" ref={button} aria-label={label} data-mascot={chibi ? "memocard-devin-q" : "memocard-devin-v3-body"}
    className="relative block cursor-pointer rounded-element outline-none focus-visible:focus-ring"
    style={{ width: 180, height: 180 }}>
    {sheets.map(({ name, url }) => <span key={name} aria-hidden="true" data-sheet={name}
      className="pointer-events-none absolute inset-y-0 left-[30px] w-[120px]"
      style={{ backgroundImage: `url(${url})`, backgroundSize: "300% 300%",
        visibility: sheet === name ? "visible" : "hidden",
        backgroundPosition: sheet === name ? `${cell % 3 * 50}% ${Math.floor(cell / 3) * 50}%` : undefined }} />)}
    {mark && <span key={mark} aria-hidden="true" className="zhixing-mark absolute inset-0 pointer-events-none"
      data-motion={sheet}
      style={{ animationDuration: duration + "ms" }}>
      <EmoteMark name={mark} portrait={false} />
    </span>}
  </button>;
}

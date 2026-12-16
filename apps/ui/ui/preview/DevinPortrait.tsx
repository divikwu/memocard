import { useCallback, useEffect, useRef, useState, type ComponentProps, type ReactNode } from "react";
import reactions from "../../mascot-fixtures/memocard-devin-portrait-reactions.webp";
import props from "../../mascot-fixtures/memocard-devin-portrait-props.webp";
import hands from "../../mascot-fixtures/memocard-devin-portrait-hands.webp";
import devinV2Reactions from "../../mascot-fixtures/memocard-devin-studio-portrait-reactions.webp";
import devinBodyReactions from "../../mascot-fixtures/memocard-devin-studio-reactions.webp";
import { studioBody, studioPortrait } from "./devinClips";
import miaReactions from "../../mascot-fixtures/memocard-mia-portrait-reactions.webp";
import miaHands from "../../mascot-fixtures/memocard-mia-portrait-hands.webp";
import miaEmotions from "../../mascot-fixtures/memocard-mia-portrait-emotions.webp";
import cocoReactions from "../../mascot-fixtures/memocard-coco-portrait-reactions.webp";
import cocoHands from "../../mascot-fixtures/memocard-coco-portrait-hands.webp";
import cocoEmotions from "../../mascot-fixtures/memocard-coco-portrait-emotions.webp";
import cocoBreeze from "../../mascot-fixtures/memocard-coco-portrait-breeze.webp";
import { EmoteMark } from "./Zhixing";

type Mark = ComponentProps<typeof EmoteMark>["name"];
export type Frame = [cell: number, ms: number, mark?: Mark, sheet?: string];
export type Clip = { sheet: string; frames: Frame[]; peak: number; lowerOnInterrupt?: boolean };

function lift(sheet: string, start: number, hold: number, mark?: Mark): Clip {
  return { sheet, peak: 2, lowerOnInterrupt: true, frames: [
    [start, 90], [start + 1, 95], [start + 2, hold, mark], [start + 1, 100], [start, 95],
  ] };
}

function blinkClip(sheet: string): Clip {
  return { sheet, peak: 1, frames: [[3, 45], [4, 65], [3, 40], [5, 65]] };
}

function devinGestures(reactions: string, props: string, hands: string) {
  const photo = lift(props, 0, 350, "flash");
  const coffee = lift(props, 3, 550, "notes");
  const glasses = lift(props, 6, 330, "glint");
  const peace = lift(hands, 0, 420, "sparkles");
  const heart = lift(hands, 3, 530, "hearts");
  const hair = lift(hands, 6, 370);
  const idea: Clip = { sheet: reactions, peak: 2, frames: [[0, 340, "question"], [1, 140], [2, 470, "bulb"]] };
  const sleep: Clip = { sheet: reactions, peak: 1, frames: [[6, 360], [7, 1100, "sleep"], [8, 320, "question"]] };
  return {
    className: "devin-portrait",
    clicks: [photo, coffee, glasses, idea, peace, heart, sleep],
    rests: [coffee, idea, hair, sleep],
    blink: blinkClip(reactions),
    preload: [props, hands],
  };
}

const miaCoffee = lift(miaReactions, 6, 550, "notes");
const miaIdea: Clip = { sheet: miaEmotions, peak: 2, frames: [
  [0, 400, "question"], [1, 130], [2, 540, "bulb"], [8, 160],
] };
const miaSleep: Clip = { sheet: miaEmotions, peak: 3, frames: [
  [3, 180], [4, 360], [5, 200], [6, 1100, "sleep"], [7, 350, "question"], [8, 250],
] };
const miaClicks = [
  lift(miaReactions, 0, 350, "flash"), miaCoffee, miaIdea,
  lift(miaHands, 0, 420, "sparkles"), lift(miaHands, 3, 530, "hearts"), miaSleep,
];
const miaRests = [miaCoffee, miaIdea, lift(miaHands, 6, 440), miaSleep];

const cocoDrink = lift(cocoReactions, 6, 580, "notes");
const cocoDiscovery: Clip = { sheet: cocoEmotions, peak: 2, frames: [
  [0, 360, "question"], [1, 190], [2, 550, "bulb"],
] };
const cocoSleep: Clip = { ...miaSleep, sheet: cocoEmotions };
const cocoWind: Clip = { sheet: cocoBreeze, peak: 3, frames: [
  [0, 110], [1, 140], [2, 240], [3, 460], [2, 180], [4, 160], [5, 120],
] };
const cocoClicks = [
  lift(cocoReactions, 0, 360, "flash"), cocoDrink, lift(cocoHands, 0, 560, "sparkles"),
  cocoDiscovery, lift(cocoHands, 3, 460, "sparkles"), lift(cocoHands, 6, 620, "hearts"), cocoSleep,
];
const cocoRests = [cocoWind, lift(cocoBreeze, 6, 440), cocoDrink, cocoSleep];

const portraits = {
  "memocard-zhixing-portrait": devinGestures(reactions, props, hands),
  "memocard-devin-v2-portrait": { className: "devin-portrait", ...studioPortrait, blink: blinkClip(devinV2Reactions) },
  "memocard-devin-v2": { className: "devin-portrait", ...studioBody, blink: blinkClip(devinBodyReactions) },
  "memocard-mia-portrait": { className: "mia-portrait", clicks: miaClicks, rests: miaRests, blink: blinkClip(miaReactions), preload: [miaHands, miaEmotions] },
  "memocard-coco-portrait": { className: "coco-portrait", clicks: cocoClicks, rests: cocoRests, blink: blinkClip(cocoReactions), preload: [cocoHands, cocoEmotions, cocoBreeze] },
};
const reduced = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

type Pose = { clip: Clip; frame: Frame; idle: boolean };

export function DevinPortrait({ children }: { children: ReactNode }) {
  return <Portrait id="memocard-zhixing-portrait">{children}</Portrait>;
}

export function DevinV2Portrait({ children }: { children: ReactNode }) {
  return <Portrait id="memocard-devin-v2-portrait">{children}</Portrait>;
}

export function DevinBody({ children }: { children: ReactNode }) {
  return <Portrait id="memocard-devin-v2">{children}</Portrait>;
}

export function MiaPortrait({ children }: { children: ReactNode }) {
  return <Portrait id="memocard-mia-portrait">{children}</Portrait>;
}

export function CocoPortrait({ children }: { children: ReactNode }) {
  return <Portrait id="memocard-coco-portrait">{children}</Portrait>;
}

function Portrait({ id, children }: { id: keyof typeof portraits; children: ReactNode }) {
  const { className, clicks, rests, blink, preload } = portraits[id];
  const studio = id === "memocard-devin-v2" || id === "memocard-devin-v2-portrait";
  const root = useRef<HTMLDivElement>(null);
  const [pose, setPose] = useState<Pose | null>(null);
  const timer = useRef<number | undefined>(undefined);
  const selection = useRef<number | undefined>(undefined);
  const last = useRef({ at: -Infinity, index: -1 });
  const recent = useRef<Clip[]>([]);
  const busy = pose !== null;

  const play = useCallback((clip: Clip, idle = false, start = 0) => {
    window.clearTimeout(timer.current);
    const still = reduced();
    function show(i: number) {
      const frame = clip.frames[i];
      setPose(frame ? { clip, frame, idle } : null);
      if (frame) {
        // Fit the last few lowering poses into the tap window without skipping the handoff.
        const duration = studio && start > 0 ? Math.min(frame[1], 60) : frame[1];
        timer.current = window.setTimeout(() => show(still ? clip.frames.length : i + 1), still ? 900 : duration);
      }
    }
    show(still ? clip.peak : start);
  }, [studio]);

  useEffect(() => {
    for (const url of preload) new Image().src = url;
    return () => {
      window.clearTimeout(timer.current);
      window.clearTimeout(selection.current);
    };
  }, [preload]);

  useEffect(() => {
    if (busy || reduced()) return;
    function rest() {
      const direction = root.current?.querySelector<HTMLElement>("button > span > span")?.style.backgroundPosition;
      if (reduced()) return;
      if (direction !== "50% 50%") {
        timeout = window.setTimeout(rest, 2000);
        return;
      }
      const options = rests.filter(clip => !recent.current.includes(clip));
      const clip = options[Math.floor(Math.random() * options.length)];
      recent.current = [clip, ...recent.current.slice(0, 1)];
      play(clip, true);
    }
    const delay = recent.current.length || last.current.at !== -Infinity ? 8000 : 5000;
    let timeout = window.setTimeout(rest, delay + Math.random() * 3000);
    return () => window.clearTimeout(timeout);
  }, [busy, rests, play]);

  return <div ref={root} className={`${className} relative isolate`} data-mascot={id}
    data-gesture={pose ? (pose.idle ? "idle" : "click") : undefined}
    onClickCapture={event => {
      // Keep page-mascot's native direction tracking. Collect taps before raising a prop.
      event.stopPropagation();
      const now = performance.now();
      const reset = id === "memocard-zhixing-portrait" && now - last.current.at >= 1600;
      const index = reset ? 0 : (last.current.index + 1) % clicks.length;
      last.current = { at: now, index };
      window.clearTimeout(selection.current);
      if (reduced()) {
        selection.current = undefined;
        return play(clicks[index]);
      }
      if (selection.current === undefined) {
        if (pose?.clip.lowerOnInterrupt) {
          const { clip, frame } = pose;
          const i = clip.frames.indexOf(frame);
          const steps = studio ? Math.max(1, Math.min(i, clip.frames.length - i - 1, 3))
            : frame === clip.frames[clip.peak] ? 2 : 1;
          play(clip, false, clip.frames.length - steps);
        } else if (!studio || pose || index % 3 === 0) play(blink);
      }
      selection.current = window.setTimeout(() => {
        selection.current = undefined;
        play(clicks[index]);
      }, 185);
    }}>
    {children}
    {pose && <span className="zhixing-gesture" aria-hidden="true" style={{
      backgroundImage: `url(${pose.frame[3] ?? pose.clip.sheet})`,
      backgroundPosition: `${pose.frame[0] % 3 * 50}% ${Math.floor(pose.frame[0] / 3) * 50}%`,
    }}>
      {pose.frame[2] && <span className="zhixing-mark" key={pose.frame[2]} style={{ animationDuration: `${pose.frame[1]}ms` }}>
        <EmoteMark name={pose.frame[2]} portrait={id !== "memocard-devin-v2"} />
      </span>}
    </span>}
  </div>;
}

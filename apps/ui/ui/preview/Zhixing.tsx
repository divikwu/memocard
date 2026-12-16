import { useCallback, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import sketch from "../../mascot-fixtures/memocard-zhixing-sketch.webp";
import daily from "../../mascot-fixtures/memocard-zhixing-portrait-daily.webp";
import turn from "../../mascot-fixtures/memocard-zhixing-portrait-turn.webp";
import gaze from "../../mascot-fixtures/memocard-zhixing-portrait-gaze.webp";
import lift from "../../mascot-fixtures/memocard-zhixing-portrait-lift.webp";
import motion from "../../mascot-fixtures/memocard-zhixing-portrait-motion.webp";
import hands from "../../mascot-fixtures/memocard-zhixing-portrait-hands.webp";
import portraitEmotions from "../../mascot-fixtures/memocard-zhixing-portrait-emotions.webp";
import fullBodyEmotions from "../../mascot-fixtures/memocard-zhixing-emotions.webp";
import portraitBeats from "../../mascot-fixtures/memocard-zhixing-portrait-beats.webp";
import fullBodyBeats from "../../mascot-fixtures/memocard-zhixing-beats.webp";
import marks from "../../mascot-fixtures/memocard-zhixing-marks.webp";
import accents from "../../mascot-fixtures/memocard-devin-studio-accents.webp";

// Atlas cell, center and size on the 180px stage for the full figure and portrait.
const emotes = {
  rays:     [0, [132, 25, 38]],
  sparkles: [1, [128, 37, 40], [24, 50, 44]],
  glint:    [2, [98, 78, 16], [111, 65, 26]],
  bulb:     [3, [126, 32, 40], [151, 34, 48]],
  question: [4, [125, 33, 38], [27, 43, 44]],
  flash:    [5, [78, 45, 26], [57, 72, 34]],
  hearts:   [6, [126, 37, 38], [150, 53, 46]],
  sleep:    [7, [128, 32, 42], [146, 38, 50]],
  notes:    [8, [127, 37, 38], [154, 48, 40]],
  surprise: [9, [125, 31, 36], [151, 44, 42]],
  ellipsis: [10, [127, 35, 38], [150, 42, 46]],
  speed:    [11, [48, 111, 37]],
  breathe:  [12, [129, 45, 35]],
  laugh:    [13, [129, 37, 42], [151, 45, 42]],
  wave:     [14, [45, 34, 32], [24, 50, 36]],
} as const;
type Emote = keyof typeof emotes;

function cell(index: number) {
  return `${index % 3 * 50}% ${Math.floor(index / 3) * 50}%`;
}

export function EmoteMark({ name, portrait }: { name: Emote; portrait: boolean }) {
  const [index, body, head] = emotes[name];
  const [x, y, size] = portrait && head ? head : body;
  return <span data-emote={name} style={{
    left: x - size / 2, top: y - size / 2, width: size, height: size,
    backgroundImage: `url(${index < 9 ? marks : accents})`, backgroundPosition: cell(index % 9),
  }} />;
}

type Sheet = "reactions" | "moments" | "sketch" | "emotions" | "beats" | "daily" | "gaze" | "lift" | "motion" | "hands";
type Frame = [sheet: Sheet, cell: number, holdMs: number, emote?: Emote, release?: Frame[]];

// Adjacent poses share a short way back to rest if the next tap arrives mid-gesture.
function withRelease(release: Frame[], ...frames: Frame[]): Frame[] {
  return frames.map(([sheet, index, ms, mark]) => [sheet, index, ms, mark, release]);
}

const blink: Frame[] = [["reactions", 3, 45], ["reactions", 4, 50], ["reactions", 3, 40]];
const handDown: Frame = ["hands", 0, 75];
const lowerHand: Frame[] = [["hands", 8, 75], handDown];
const cameraDown: Frame = ["motion", 5, 60];
const cupDown: Frame = ["lift", 5, 60];
const portraitPhoto: Frame[] = [
  ["motion", 0, 55],
  ...withRelease([cameraDown], ["motion", 1, 45], ["lift", 7, 45]),
  ...withRelease([["lift", 8, 70], cameraDown],
    ["motion", 2, 45], ["motion", 3, 45], ["motion", 4, 60], ["daily", 7, 315, "flash"],
    ["motion", 4, 65], ["motion", 3, 45]),
  ...withRelease([cameraDown], ["lift", 8, 45], ["daily", 6, 55], ["daily", 8, 110]),
  cameraDown,
];
const portraitCoffee: Frame[] = [
  ["lift", 0, 45], ["lift", 6, 45],
  ...withRelease([["lift", 6, 70], cupDown], ["lift", 1, 45], ["motion", 6, 45], ["daily", 0, 85], ["lift", 2, 45]),
  ...withRelease([["lift", 4, 70], cupDown], ["daily", 1, 45], ["motion", 7, 45], ["lift", 3, 60], ["daily", 2, 500, "notes"]),
  ...withRelease([cupDown], ["lift", 4, 90], ["motion", 8, 105], ["lift", 6, 60]), cupDown,
];
const heart: Frame[] = [
  ["emotions", 6, 160], ["emotions", 7, 180], ["beats", 6, 150],
  ["emotions", 8, 390, "hearts"], ["beats", 7, 440, "hearts"], ["beats", 6, 100], ["beats", 8, 160],
];
const sleep: Frame[] = [
  ["emotions", 3, 210], ["emotions", 4, 380], ["emotions", 5, 590, "sleep"],
  ["beats", 3, 510, "sleep"], ["beats", 4, 270], ["beats", 5, 340, "question"],
];
const portraitSleep: Frame[] = [
  ["emotions", 3, 210],
  ...withRelease(lowerHand, ["hands", 6, 130], ["emotions", 4, 350], ["hands", 7, 160],
    ["emotions", 5, 590, "sleep"], ["beats", 3, 510, "sleep"], ["beats", 4, 230]),
  ...lowerHand, ["beats", 5, 340, "question"],
];
const draw: Frame[] = [
  ["sketch", 0, 150], ["sketch", 1, 135], ["sketch", 2, 150], ["sketch", 3, 280],
  ["sketch", 4, 480, "bulb"], ["sketch", 5, 310], ["sketch", 6, 180], ["sketch", 7, 320],
  ["sketch", 8, 780, "sparkles"], ["sketch", 7, 160], ["sketch", 6, 130], ["sketch", 1, 130], ["sketch", 0, 140],
];
const portrait: Frame[][] = [
  portraitPhoto, portraitCoffee,
  [handDown, ["hands", 1, 65], ...withRelease([["hands", 1, 70], handDown],
    ["reactions", 0, 80], ["reactions", 6, 85], ["reactions", 1, 500, "glint"], ["reactions", 6, 90],
    ["reactions", 0, 80]), ["hands", 1, 65], handDown],
  [["moments", 0, 390, "question"], ["moments", 1, 250], ["reactions", 7, 140], ["moments", 2, 680, "bulb"], ["reactions", 8, 180]],
  [handDown, ["hands", 2, 70], ...withRelease([["hands", 2, 75], handDown],
    ["moments", 7, 130], ["moments", 8, 640, "sparkles"], ["hands", 3, 100]),
    ["hands", 2, 70], handDown, ["moments", 6, 130]],
  [["emotions", 6, 150], handDown, ["hands", 8, 80],
    ...withRelease(lowerHand, ["emotions", 7, 160], ["beats", 6, 150]),
    ...withRelease([["hands", 4, 75], handDown], ["emotions", 8, 390, "hearts"], ["beats", 7, 440, "hearts"]),
    ["hands", 4, 95], handDown, ["beats", 8, 150]],
  portraitSleep,
];
const bodyPhoto: Frame[] = [
  ["reactions", 0, 115], ["reactions", 6, 90], ["reactions", 1, 480, "flash"], ["reactions", 6, 95], ["reactions", 0, 125],
];
const fullBody: Frame[][] = [
  bodyPhoto,
  [["moments", 0, 135], ["reactions", 2, 240], ["moments", 1, 120], ["moments", 2, 610, "notes"], ["moments", 1, 140], ["moments", 0, 160]],
  [["moments", 3, 160], ["moments", 4, 290, "glint"], ["moments", 5, 145], ["reactions", 8, 620, "rays"], ["moments", 5, 170]],
  [["moments", 6, 180], ["moments", 7, 190], ["reactions", 7, 470, "question"], ["moments", 8, 680, "bulb"], ["moments", 7, 120], ["moments", 6, 140]],
  draw, heart, sleep,
];
const glance: Frame[] = [["moments", 0, 220], ["moments", 1, 440, "question"], ["moments", 2, 580, "bulb"]];
const watch: Frame[] = [["moments", 3, 170], ["moments", 4, 460, "glint"], ["moments", 3, 170]];
const blush: Frame[] = [
  handDown, ...withRelease(lowerHand, ["moments", 3, 110], ["moments", 4, 140], ["moments", 5, 200],
    ["emotions", 7, 630, "hearts"], ["hands", 5, 115]), ...lowerHand, ["emotions", 6, 180],
];
const portraitIdle = [portraitCoffee, glance, blush, portraitSleep];
const fullBodyIdle = [null, draw, null, watch, null, bodyPhoto, null, sleep];

type Pose = { frame: Frame; idle: boolean; mark?: Emote };
const tapWindow = 210;
const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

// page-mascot owns direction selection, including the dead zone and sector hysteresis.
function direction(root: HTMLDivElement | null) {
  const position = root?.querySelector<HTMLElement>("button > span > span")?.style.backgroundPosition;
  if (!position) return 4;
  const [x, y] = position.split(" ").map(parseFloat);
  return (x + 3 * y) / 50;
}

type Look = { sheet: "gaze" | "turn"; index: number };

type Props = { id: string; reactions: string; moments: string; children: ReactNode };

export function Zhixing({ id, reactions, moments, children }: Props) {
  const isPortrait = id === "memocard-zhixing-portrait";
  const sheets = {
    reactions, moments, sketch, daily, turn, gaze, lift, motion, hands,
    emotions: isPortrait ? portraitEmotions : fullBodyEmotions,
    beats: isPortrait ? portraitBeats : fullBodyBeats,
  };
  const gestures = isPortrait ? portrait : fullBody;
  const root = useRef<HTMLDivElement>(null);
  const last = useRef({ at: 0, count: 0 });
  const collecting = useRef(false);
  const recentIdle = useRef<Frame[][]>([]);
  const timer = useRef<number | undefined>(undefined);
  const [pose, setPose] = useState<Pose | null>(null);
  const busy = pose !== null;
  const [look, setLook] = useState<Look | null>(null);

  // Read only sector changes. Never queue old destinations behind a fast pointer.
  useLayoutEffect(() => {
    const layer = root.current?.querySelector("button > span > span");
    if (!isPortrait || !layer || busy || reducedMotion()) return;
    let head = 4;
    let timeout: number;
    function follow() {
      const next = direction(root.current);
      const from = head;
      window.clearTimeout(timeout);
      function halfTurn(index: number) {
        head = next;
        setLook({ sheet: "turn", index });
        timeout = window.setTimeout(() => setLook(null), 55);
      }
      // Adjacent views already share an angle. Only cross the front on a reversal.
      const across = Math.abs(from % 3 - next % 3) === 2 || Math.abs(Math.floor(from / 3) - Math.floor(next / 3)) === 2;
      if (next === from) setLook(null);
      else if (next === 4) halfTurn(from);
      else if (from === 4 || across) {
        head = 4;
        setLook({ sheet: "gaze", index: next });
        timeout = window.setTimeout(() => halfTurn(next), 55);
      } else {
        head = next;
        setLook(null);
      }
    }
    follow();
    const observer = new MutationObserver(follow);
    observer.observe(layer, { attributes: true, attributeFilter: ["style"] });
    return () => {
      observer.disconnect();
      window.clearTimeout(timeout);
      setLook(null);
    };
  }, [isPortrait, busy]);

  // Warm the short-lived frames without prioritizing them over the initial portraits.
  useEffect(() => {
    for (const url of [marks, sheets.emotions, sheets.beats]) new Image().src = url;
    for (const url of isPortrait ? [daily, turn, gaze, lift, motion, hands] : [sketch]) new Image().src = url;
  }, [isPortrait, sheets.emotions, sheets.beats]);
  useEffect(() => () => window.clearTimeout(timer.current), []);

  const play = useCallback((sequence: Frame[], idle = false) => {
    window.clearTimeout(timer.current);
    const reduced = reducedMotion();
    if (reduced && idle) return;
    function show(frames: Frame[], index = 0) {
      if (index === 0 && portraitIdle.includes(frames)) {
        recentIdle.current = [frames, ...recentIdle.current.slice(0, 1)];
      }
      let frame = frames[index];
      // Further taps move the deadline without replaying the lead-in.
      if (!frame && collecting.current) {
        const wait = last.current.at + tapWindow - performance.now();
        if (wait > 0) {
          timer.current = window.setTimeout(() => show(frames, index), Math.ceil(wait));
          return;
        }
        collecting.current = false;
        show(portrait[last.current.count - 1]);
        return;
      }
      if (!frame && isPortrait && !reduced && frames[index - 1]?.[3]) frame = ["daily", 4, 65];
      if (!frame) return setPose(null);
      // Retain the outgoing symbol for one pose so its opacity can settle.
      setPose(prev => ({ frame, idle, mark: frame[3] ?? (isPortrait ? prev?.frame[3] : undefined) }));
      timer.current = window.setTimeout(() => show(frames, index + 1), reduced ? 700 : frame[2]);
    }
    show(reduced ? [sequence.reduce((a, b) => a[2] > b[2] ? a : b)] : sequence);
  }, [isPortrait]);

  useEffect(() => {
    if (!isPortrait || busy || reducedMotion()) return;
    let timeout: number;
    function schedule() {
      const first = !recentIdle.current.length && !last.current.count;
      const delay = first ? 5000 + Math.random() * 2000 : 8000 + Math.random() * 5000;
      timeout = window.setTimeout(() => {
        if (document.hidden || direction(root.current) !== 4) return schedule();
        // Avoid alternating the same two gestures even when the random picks repeat.
        const options = portraitIdle.filter(action => !recentIdle.current.includes(action));
        const next = first ? portraitCoffee : options[Math.floor(Math.random() * options.length)];
        play(next, true);
      }, delay);
    }
    schedule();
    return () => window.clearTimeout(timeout);
  }, [busy, isPortrait, play]);

  const eyes = pose && blink.includes(pose.frame);
  const lowering = pose?.frame === cameraDown || pose?.frame === cupDown;
  return <div ref={root} className="relative isolate" data-mascot={id}
    data-lowering={lowering || undefined}
    data-gaze={eyes ? "gaze" : look?.sheet}
    data-gesture={pose ? (pose.idle ? "idle" : "click") : undefined}
    onClickCapture={event => {
      // Keep page-mascot's native button and gaze tracking, replacing its fixed 560ms click.
      event.stopPropagation();
      const now = performance.now();
      const count = now - last.current.at < 1600 ? last.current.count % gestures.length + 1 : 1;
      last.current = { at: now, count };
      if (!isPortrait || reducedMotion()) {
        collecting.current = false;
        play(gestures[count - 1]);
        return;
      }
      if (collecting.current) return;
      collecting.current = true;
      const lead: Frame[] = [];
      if (pose) {
        const [sheet, index, , mark, release] = pose.frame;
        // Finish a reflection on the lens before the lens moves away.
        if (mark === "flash" || mark === "glint") lead.push([sheet, index, 65]);
        if (release) lead.push(...release);
      } else {
        const target = direction(root.current);
        if (target === 4) lead.push(...blink);
        else lead.push(["gaze", target, 75]);
      }
      play([...lead, ["daily", 4, 50]]);
    }}
    onAnimationIteration={event => {
      if (isPortrait || event.animationName !== "yubai-blink" || pose) return;
      const cycle = Math.round(event.elapsedTime / 5) - 1;
      const gesture = fullBodyIdle[cycle % fullBodyIdle.length];
      if (gesture) play(gesture, true);
    }}>
    {children}
    <span className="zhixing-gesture" aria-hidden="true" style={{
      backgroundImage: `url(${sheets[pose?.frame[0] ?? look?.sheet ?? "moments"]})`,
      backgroundPosition: pose ? cell(pose.frame[1]) : look ? cell(look.index) : undefined,
    }}>
      {pose?.mark && <span className="zhixing-mark" data-fading={!pose.frame[3] || undefined}>
        <EmoteMark key={pose.mark} name={pose.mark} portrait={isPortrait} />
      </span>}
    </span>
  </div>;
}

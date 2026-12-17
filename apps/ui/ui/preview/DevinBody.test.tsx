// @vitest-environment jsdom
import { act, cleanup, fireEvent, render } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { DevinBody } from "./DevinBody";
import { bodyActions, chibiActions } from "./devinBodyClips";

function mount(reduce = false, chibi = false) {
  vi.useFakeTimers();
  vi.spyOn(Math, "random").mockReturnValue(0);
  const media = Object.assign(new EventTarget(), { matches: reduce });
  vi.stubGlobal("matchMedia", () => media);
  const { getByRole } = render(<DevinBody label="阿迪全身" chibi={chibi} />);
  const button = getByRole("button");
  const pose = () => {
    const shown = button.querySelectorAll<HTMLElement>('[data-sheet][style*="visibility: visible"]');
    expect(shown).toHaveLength(1);
    return [shown[0].dataset.sheet, shown[0].style.backgroundPosition];
  };
  return { button, pose, click: () => fireEvent.click(button) };
}

const advance = (n: number) => act(() => vi.advanceTimersByTime(n));
const move = (x: number, y: number) => fireEvent.pointerMove(window, { clientX: x, clientY: y });

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it("stops active motion and restarts idle timers when the preference changes", () => {
  const { button } = mount();
  fireEvent.click(button);
  advance(500);
  const preference = window.matchMedia("(prefers-reduced-motion: reduce)");
  function change(matches: boolean) {
    Object.assign(preference, { matches });
    act(() => { preference.dispatchEvent(new Event("change")); });
  }
  change(true);
  expect(vi.getTimerCount()).toBe(0);
  change(false);
  expect(vi.getTimerCount()).toBeGreaterThan(0);
});

it("looks first, then turns the head and shoulders, blinking at the same angle", () => {
  const { pose } = mount();
  move(140, -140);
  expect(pose()).toEqual(["gaze", "100% 0%"]);
  advance(105);
  expect(pose()).toEqual(["turn", "100% 0%"]);
  advance(75);
  expect(pose()).toEqual(["directions", "100% 0%"]);
  advance(2900);
  expect(pose()).toEqual(["closed", "100% 0%"]);
  advance(155);
  move(140, 0);
  expect(pose()).toEqual(["directions", "100% 50%"]);
});

it("collects rapid taps without showing the skipped camera and recovers the latest gaze", () => {
  const { button, pose, click } = mount();
  click();
  advance(100);
  click();
  advance(135);
  expect(pose()[0]).not.toBe("photo");
  advance(400);
  expect(pose()[0]).toBe("coffee");
  move(-120, 120);
  advance(2200);
  expect(pose()).toEqual(["directions", "0% 100%"]);
  expect(button.querySelector("[data-emote]")).toBeNull();
});

it("does not lose a click during a short release or cut a longer prop release short", () => {
  const { button, pose, click } = mount();
  click();
  advance(880);
  expect(button.querySelector("[data-emote=flash]")).toBeTruthy();
  click();
  advance(190);
  expect(pose()[0]).toBe("photo");
  expect(button.querySelector("[data-emote]")).toBeNull();
  advance(200);
  expect(pose()[0]).toBe("sample");
  click();
  advance(630);
  expect(button.querySelector("[data-emote=glint]")).toBeTruthy();
});

it("waits for a short gesture to settle before scheduling another breath", () => {
  const { pose, click } = mount();
  click();
  click();
  click();
  advance(335);
  move(-130, -130);
  advance(1450);
  expect(pose()).toEqual(["directions", "0% 0%"]);
  advance(1250);
  expect(pose()).toEqual(["exhale", "0% 0%"]);
});

it.each([false, true])("uses its own sheets and cycles through all twenty actions in reduced motion (chibi=%s)", chibi => {
  const { button, pose, click } = mount(true, chibi);
  const id = chibi ? "memocard-devin-q" : "memocard-devin-v3-body";
  const sheets = button.querySelectorAll<HTMLElement>("[data-sheet]");
  expect(sheets).toHaveLength(chibi ? 24 : 20);
  for (const sheet of sheets) expect(sheet.style.backgroundImage).toContain(`${id}-${sheet.dataset.sheet}.webp`);
  const actions = chibi ? chibiActions : bodyActions;
  expect(actions).toHaveLength(20);
  for (const action of [...actions, actions[0]]) {
    click();
    const [sheet, , , mark] = action.frames[action.peak];
    expect(pose()[0]).toBe(sheet);
    expect(button.querySelector("[data-emote]")?.getAttribute("data-emote")).toBe(mark);
    advance(920);
    expect(pose()).toEqual(["directions", "50% 50%"]);
  }
  expect(vi.getTimerCount()).toBe(0);
});

it("keeps the Q head turned when the pointer drifts within its current sector during a breath", () => {
  const { pose } = mount(false, true);
  move(160, 0);
  advance(1450);
  expect(pose()).toEqual(["exhale", "100% 50%"]);
  move(162, 2);
  expect(pose()).toEqual(["exhale", "100% 50%"]);
  move(0, 0);
  expect(pose()).toEqual(["turn", "100% 50%"]);
  advance(80);
  expect(pose()).toEqual(["directions", "50% 50%"]);
});

it("finishes the Q turn back to center even when an idle blink falls mid-turn", () => {
  const { pose } = mount(false, true);
  move(160, 0);
  advance(2960);
  move(0, 0);
  advance(40);
  expect(pose()).toEqual(["turn", "100% 50%"]);
  advance(30);
  expect(pose()).toEqual(["directions", "50% 50%"]);
});

it("lets a new pointer target interrupt the Q turn without a stale completion", () => {
  const { pose } = mount(false, true);
  move(160, 0);
  advance(175);
  move(0, 0);
  advance(40);
  move(-160, 0);
  advance(45);
  expect(pose()).toEqual(["gaze", "0% 50%"]);
  advance(125);
  expect(pose()).toEqual(["directions", "0% 50%"]);
});

it("plays each Q pose in order and settles without a blank or leftover symbol", () => {
  const { button, pose, click } = mount(false, true);
  expect(chibiActions.map(a => a.name)).toEqual(bodyActions.map(a => a.name));
  for (const action of chibiActions) {
    click();
    advance(185);
    for (const [sheet, cell, ms, mark] of action.frames) {
      expect(pose()).toEqual([sheet, `${cell % 3 * 50}% ${Math.floor(cell / 3) * 50}%`]);
      expect(button.querySelectorAll("[data-emote]")).toHaveLength(mark ? 1 : 0);
      advance(ms);
    }
    expect(pose()).toEqual(["directions", "50% 50%"]);
    expect(button.querySelector("[data-emote]")).toBeNull();
  }
});

it.each([
  ["heart", "lean", [0, 1, 2, 1, 0]],
  ["hello", "lean", [3, 4, 5, 4, 3]],
  ["surprise", "lean", [6, 7, 8]],
  ["sip", "cup", [0, 1, 2, 3, 4, 5, 6, 7, 8, 8, 7, 6, 5, 4, 3, 2, 1, 0]],
] as const)("keeps the Q %s approach and recovery poses in order", (name, sheet, cells) => {
  const { frames } = chibiActions.find(action => action.name === name)!;
  expect(frames.filter(f => f[0] === sheet).map(f => f[1])).toEqual(cells);
});

it("passes the Q waist in both directions and reverses a half-raised hand on interruption", () => {
  const { click, pose } = mount(false, true);
  const push = chibiActions[2];
  const hands = push.frames.map(([sheet, cell]) => sheet + cell);
  expect(hands.slice(0, 3)).toEqual(["sample1", "bridge2", "sample2"]);
  expect(hands.slice(-4)).toEqual(["sample2", "bridge2", "sample1", "sample0"]);
  click();
  click();
  click();
  advance(185 + 70 + 65);
  expect(pose()).toEqual(["sample", "100% 0%"]);
  click();
  expect(pose()).toEqual(["bridge", "100% 0%"]);
  advance(45);
  expect(pose()).toEqual(["sample", "50% 0%"]);
  advance(45);
  expect(pose()).toEqual(["sample", "0% 0%"]);
});

it("puts the Q cup away before leaning, then follows the latest pointer after a burst", () => {
  const { button, click, pose } = mount(false, true);
  const sip = chibiActions[1];
  click();
  click();
  advance(185 + sip.frames.slice(0, sip.peak).reduce((ms, f) => ms + f[2], 0));
  expect(button.querySelector("[data-emote=notes]")).toBeTruthy();
  click();
  advance(45);
  click();
  click();
  click();
  expect(button.querySelector("[data-emote]")).toBeNull();
  for (let cell = 8; cell >= 0; cell--) {
    expect(pose()).toEqual(["cup", `${cell % 3 * 50}% ${Math.floor(cell / 3) * 50}%`]);
    advance(45);
  }
  expect(pose()).toEqual(["props", "0% 50%"]);
  advance(3 * 45);
  expect(pose()).toEqual(["sample", "0% 0%"]);
  const heart = chibiActions[5];
  advance(45 + heart.frames.slice(0, heart.peak).reduce((ms, f) => ms + f[2], 0));
  expect(button.querySelector("[data-emote=hearts]")).toBeTruthy();
  move(-120, 120);
  advance(heart.frames.slice(heart.peak).reduce((ms, f) => ms + f[2], 0));
  expect(pose()).toEqual(["gaze", "0% 100%"]);
  advance(170);
  expect(pose()).toEqual(["directions", "0% 100%"]);
});

it("settles the Q grip before starting another reach when interrupted mid-lift", () => {
  const { pose, click } = mount(false, true);
  const photo = chibiActions[0];
  click();
  advance(185 + photo.frames.slice(0, 5).reduce((ms, f) => ms + f[2], 0));
  expect(pose()).toEqual(["photo", "50% 50%"]);
  click();
  advance(5 * 45);
  expect(pose()).toEqual(["sample", "0% 0%"]);
  advance(45);
  expect(pose()).toEqual(["sample", "50% 0%"]);
});

it("finishes removing the Q headphones before accepting the last tap in a burst", () => {
  const { button, pose, click } = mount(false, true);
  const music = chibiActions.find(a => a.name === "music")!;
  for (let n = 0; n <= chibiActions.indexOf(music); n++) click();
  advance(185 + music.frames.slice(0, music.peak).reduce((ms, f) => ms + f[2], 0));
  expect(button.querySelector("[data-emote=notes]")).toBeTruthy();
  click();
  advance(75);
  click();
  const release = new Set<string>();
  for (let n = 0; n < 28; n++) {
    const [sheet, cell] = pose();
    expect(sheet).not.toBe("sketch");
    release.add(`${sheet} ${cell}`);
    advance(20);
  }
  expect(release.has("bridge 50% 50%")).toBe(true);
  expect(release.has("music 0% 0%")).toBe(true);
  advance(300);
  expect(pose()[0]).toBe("depart");
});

it("leaves life scenes out of the click order and cleans up the idle timers", () => {
  const { click, pose } = mount();
  advance(18500);
  expect(pose()[0]).toBe("coffee");
  move(150, 0);
  advance(500);
  click();
  advance(420);
  expect(pose()[0]).toBe("photo");
  cleanup();
  expect(vi.getTimerCount()).toBe(0);
});

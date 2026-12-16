// @vitest-environment jsdom
import { act, cleanup, fireEvent, render } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { DevinBody } from "./DevinBody";
import { bodyActions } from "./devinBodyClips";

function mount(reduce = false) {
  vi.useFakeTimers();
  vi.spyOn(Math, "random").mockReturnValue(0);
  const media = Object.assign(new EventTarget(), { matches: reduce });
  vi.stubGlobal("matchMedia", () => media);
  const { getByRole } = render(<DevinBody label="阿迪全身" />);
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

it("cycles through all twenty, including the last pose, and wraps in reduced motion", () => {
  const { button, pose, click } = mount(true);
  expect(bodyActions).toHaveLength(20);
  for (const action of [...bodyActions, bodyActions[0]]) {
    click();
    const [sheet, , , mark] = action.frames[action.peak];
    expect(pose()[0]).toBe(sheet);
    expect(button.querySelector("[data-emote]")?.getAttribute("data-emote")).toBe(mark);
    advance(920);
    expect(pose()).toEqual(["directions", "50% 50%"]);
  }
  expect(vi.getTimerCount()).toBe(0);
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

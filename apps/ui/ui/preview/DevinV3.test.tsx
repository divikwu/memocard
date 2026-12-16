// @vitest-environment jsdom
import { act, cleanup, fireEvent, render } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { DevinV3 } from "./DevinV3";
import { actions } from "./devinV3Clips";

function mount(reduce = false) {
  vi.useFakeTimers();
  vi.spyOn(Math, "random").mockReturnValue(0);
  const media = Object.assign(new EventTarget(), { matches: reduce });
  vi.stubGlobal("matchMedia", () => media);
  const { getByRole } = render(<DevinV3 label="阿迪" />);
  return getByRole("button");
}

const sprite = (button: HTMLElement) => Array.from(button.querySelectorAll("span")).find(s => s.style.visibility === "visible")!;
const advance = (ms: number) => act(() => vi.advanceTimersByTime(ms));
const move = (x: number, y: number) => fireEvent.pointerMove(window, { clientX: x, clientY: y });

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it("stops active motion and restarts idle timers when the preference changes", () => {
  const button = mount();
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

it("leads with the eyes, blinks in the current direction and settles without a center flash", () => {
  const button = mount();
  move(150, -150);
  expect(sprite(button).style.backgroundImage).toContain("gaze");
  advance(240);
  expect(sprite(button).style.backgroundImage).toContain("directions");
  expect(sprite(button).style.backgroundPosition).toBe("100% 0%");
  advance(2830);
  expect(sprite(button).style.backgroundImage).toContain("closed");
  expect(sprite(button).style.backgroundPosition).toBe("100% 0%");
  advance(220);
  fireEvent.click(button);
  advance(700);
  move(-160, 160);
  expect(sprite(button).style.backgroundImage).toContain("camera");
  advance(2400);
  expect(sprite(button).style.backgroundPosition).toBe("0% 100%");
});

it("collects taps before raising a prop and lowers it on interruption", () => {
  const button = mount();
  fireEvent.click(button);
  advance(130);
  fireEvent.click(button);
  advance(140);
  expect(sprite(button).style.backgroundImage).not.toContain("camera");
  advance(600);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
  fireEvent.click(button);
  advance(65);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
  expect(button.querySelector("[data-emote]")).toBeNull();
  advance(230);
  expect(sprite(button).style.backgroundImage).toContain("glasses");
  cleanup();
  expect(vi.getTimerCount()).toBe(0);
});

it("shows one still per action in reduced motion and wraps after twelve", () => {
  const button = mount(true);
  for (const mark of ["flash", "notes", "glint", "bulb", "sparkles", "hearts", "sleep", "sparkles", "laugh", "ellipsis", "hearts", "surprise", "flash"]) {
    fireEvent.click(button);
    expect(button.querySelector("[data-emote]")?.getAttribute("data-emote")).toBe(mark);
    advance(1200);
  }
  expect(vi.getTimerCount()).toBe(0);
});

it("does not turn back to the front after a side blink or a neighboring turn", () => {
  const button = mount();
  move(-150, 0);
  advance(3200);
  expect(sprite(button).style.backgroundImage).toContain("directions");
  expect(sprite(button).style.backgroundPosition).toBe("0% 50%");
  move(-150, 150);
  expect(sprite(button).style.backgroundImage).toContain("directions");
  expect(sprite(button).style.backgroundPosition).toBe("0% 100%");
});

it("interrupts a life scene on movement without advancing the click order", () => {
  const button = mount();
  advance(13000);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
  move(200, 0);
  advance(350);
  expect(sprite(button).style.backgroundPosition).toBe("100% 50%");
  fireEvent.click(button);
  advance(780);
  expect(sprite(button).style.backgroundImage).toContain("camera");
});

it("acknowledges a tap with a blink before selecting a prop", () => {
  const button = mount();
  fireEvent.click(button);
  expect(sprite(button).style.backgroundImage).toContain("half");
  advance(70);
  expect(sprite(button).style.backgroundImage).toContain("closed");
  fireEvent.click(button);
  advance(105);
  expect(sprite(button).style.backgroundImage).not.toContain("camera");
  advance(90);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
  advance(195);
  expect(button.querySelector("[data-emote=notes]")).toBeTruthy();
  advance(900);
  expect(sprite(button).style.backgroundImage).toContain("directions");
});

it("reaches the shutter quickly and puts the camera away before the next action", () => {
  const button = mount();
  fireEvent.click(button);
  advance(610);
  expect(button.querySelector("[data-emote=flash]")).toBeTruthy();
  fireEvent.click(button);
  advance(65);
  expect(sprite(button).style.backgroundImage).toContain("camera");
  advance(135);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
});

it("goes from blink to action without inserting the resting portrait for 35ms", () => {
  const button = mount();
  fireEvent.click(button);
  advance(165);
  expect(sprite(button).style.backgroundImage).toContain("half");
  advance(25);
  expect(sprite(button).style.backgroundImage).toContain("camera");
});

it("holds the last lowering pose until the next action even when only one step is needed", () => {
  const button = mount();
  fireEvent.click(button);
  advance(260);
  fireEvent.click(button);
  advance(90);
  expect(sprite(button).style.backgroundImage).toContain("camera");
  advance(80);
  expect(sprite(button).style.backgroundImage).toContain("camera");
  advance(25);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
});

it("never flashes a side glance on interruption of the first pose", () => {
  const button = mount();
  fireEvent.click(button);
  advance(195);
  move(170, 0);
  fireEvent.click(button);
  advance(30);
  expect(sprite(button).style.backgroundImage).toContain("camera");
  advance(165);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
});

it("leaves time to settle when an automatic blink was due just after a gesture", () => {
  const button = mount();
  const duration = 185 + actions.photo.frames.reduce((time, frame) => time + frame[1], 0);
  advance(3000 - duration - 20);
  fireEvent.click(button);
  advance(duration + 70);
  expect(sprite(button).style.backgroundImage).toContain("directions");
  advance(3000);
  expect(sprite(button).style.backgroundImage).toContain("closed");
});

it("keeps a close double click in a single blink until the cup arrives", () => {
  const button = mount();
  fireEvent.click(button);
  advance(40);
  fireEvent.click(button);
  advance(160);
  expect(sprite(button).style.backgroundImage).toContain("half");
  advance(30);
  expect(sprite(button).style.backgroundImage).toContain("coffee");
});

it.each([
  { taps: 8, time: 745, repeated: "100% 0%" },
  { taps: 9, time: 850, repeated: "100% 50%" },
])("does not repeat the previous peak while interrupting action $taps", ({ taps, time, repeated }) => {
  const button = mount();
  for (let i = 0; i < taps; i++) fireEvent.click(button);
  advance(time);
  fireEvent.click(button);
  for (let i = 0; i < 9; i++) {
    advance(20);
    const frame = sprite(button);
    if (frame.style.backgroundImage.includes("social")) expect(frame.style.backgroundPosition).not.toBe(repeated);
  }
});

it("starts the idea without flashing the chin-resting hand from the thinking pose", () => {
  const button = mount();
  for (let i = 0; i < 4; i++) fireEvent.click(button);
  advance(230);
  expect(sprite(button).style.backgroundImage).not.toContain("social");
  advance(180);
  expect(button.querySelector("[data-emote=question]")).toBeTruthy();
});

it.each([840, 920, 1010, 1150])("does not yawn again when interrupted at %ims", time => {
  const button = mount();
  for (let i = 0; i < 7; i++) fireEvent.click(button);
  advance(time);
  fireEvent.click(button);
  for (let i = 0; i < 9; i++) {
    advance(20);
    expect(sprite(button).style.backgroundPosition).not.toBe("100% 0%");
  }
});

it("lets the shy glance follow the raised hand without darting straight back", () => {
  const button = mount();
  for (let i = 0; i < 11; i++) fireEvent.click(button);
  advance(210);
  expect(sprite(button).style.backgroundImage).toContain("lift");
  advance(260);
  expect(sprite(button).style.backgroundImage).toContain("signs");
  expect(sprite(button).style.backgroundPosition).toBe("50% 100%");
});

it.each(Object.entries(actions))("settles %s without a prop or a wide smile before looking away", (name, clip) => {
  const button = mount();
  const order = Object.keys(actions).indexOf(name);
  for (let i = 0; i <= order; i++) fireEvent.click(button);
  const end = 185 + clip.frames.reduce((time, frame) => time + frame[1], 0);
  advance(end - 100);
  const last = sprite(button);
  expect(last.style.backgroundImage).toMatch(/-(camera|glasses|lift)\.webp/);
  expect(last.style.backgroundPosition).toBe("0% 0%");
  expect(button.querySelector("[data-emote]")).toBeNull();
  move(170, 0);
  advance(99);
  expect(sprite(button)).toBe(last);
  advance(1);
  expect(sprite(button).style.backgroundImage).toContain("gaze");
  advance(100);
  expect(sprite(button).style.backgroundPosition).toBe("100% 50%");
  expect(sprite(button).style.backgroundImage).toContain("directions");
});

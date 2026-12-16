// @vitest-environment jsdom
import { act, cleanup, fireEvent, render } from "@testing-library/react";
import { Mascot } from "page-mascot";
import { afterEach, expect, it, vi } from "vitest";
import { CocoPortrait, DevinBody, DevinPortrait, DevinV2Portrait, MiaPortrait } from "./DevinPortrait";

function mount(reduced = false, Portrait = DevinPortrait) {
  vi.useFakeTimers();
  vi.stubGlobal("matchMedia", (query: string) => ({ matches: reduced && query.includes("reduce") }));
  const { getByRole } = render(
    <Portrait><Mascot label="Portrait" size={180} directions="heads.webp" reactions="blink.webp" /></Portrait>,
  );
  const button = getByRole("button");
  const sprite = () => button.nextElementSibling as HTMLElement | null;
  return { button, sprite };
}

const advance = (ms: number) => act(() => vi.advanceTimersByTime(ms));

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it("advances Mia on each click even after a gesture ends and a long idle pause", () => {
  const { button, sprite } = mount(false, MiaPortrait);
  fireEvent.click(button);
  advance(430);
  expect(sprite()?.style.backgroundPosition).toBe("100% 0%");
  expect(sprite()?.querySelector("[data-emote=flash]")).toBeTruthy();
  advance(540);
  expect(sprite()).toBeNull();
  advance(15000);
  fireEvent.click(button);
  advance(430);
  expect(sprite()?.style.backgroundPosition).toBe("100% 100%");
  expect(sprite()?.querySelector("[data-emote=notes]")).toBeTruthy();
  advance(800);
  expect(sprite()).toBeNull();
});

it.each([
  { Portrait: MiaPortrait, marks: ["flash", "notes", "bulb", "sparkles", "hearts", "sleep"] },
  { Portrait: DevinV2Portrait, marks: ["flash", "notes", "glint", "bulb", "sparkles", "hearts", "sleep", "wave", "laugh", "ellipsis", "hearts", "surprise"] },
  { Portrait: DevinBody, marks: ["flash", "notes", "sparkles", "bulb", "sparkles", "hearts", "sleep", "wave", "notes", "sparkles", "speed", "breathe"] },
  { Portrait: CocoPortrait, marks: ["flash", "notes", "sparkles", "bulb", "sparkles", "hearts", "sleep"] },
])("cycles through $Portrait gestures and wraps back to the camera", ({ Portrait, marks }) => {
  const { button, sprite } = mount(true, Portrait);
  for (const name of [...marks, "flash"]) {
    fireEvent.click(button);
    advance(100);
    expect(sprite()?.querySelector(`[data-emote=${name}]`)).toBeTruthy();
    advance(1800);
  }
  advance(10000);
  expect(sprite()).toBeNull();
  expect(vi.getTimerCount()).toBe(0);
});

it.each([DevinV2Portrait, DevinBody])("puts away the camera before %s raises the cup", Portrait => {
  const { button, sprite } = mount(false, Portrait);
  fireEvent.click(button);
  advance(600);
  expect(sprite()?.querySelector("[data-emote=flash]")).toBeTruthy();
  fireEvent.click(button);
  const lower = sprite()?.style.backgroundPosition;
  expect(sprite()?.querySelector("[data-emote]")).toBeNull();
  advance(70);
  expect(sprite()?.style.backgroundPosition).not.toBe(lower);
  advance(690);
  expect(sprite()?.querySelector("[data-emote=notes]")).toBeTruthy();
  advance(1200);
  expect(sprite()).toBeNull();
});

it.each([DevinV2Portrait, DevinBody])("keeps %s tap order independent of random idle actions", Portrait => {
  vi.spyOn(Math, "random").mockReturnValue(0);
  const { button, sprite } = mount(false, Portrait);
  advance(5000);
  expect(button.parentElement?.dataset.gesture).toBe("idle");
  advance(3000);
  expect(sprite()).toBeNull();
  fireEvent.click(button);
  advance(95);
  fireEvent.click(button);
  advance(480);
  expect(sprite()?.querySelector("[data-emote=flash]")).toBeNull();
  advance(300);
  expect(sprite()?.querySelector("[data-emote=notes]")).toBeTruthy();
  advance(2000);
  expect(sprite()).toBeNull();
});

it("shows Mia thinking before her idea and waking up after her nap", () => {
  const { button, sprite } = mount(false, MiaPortrait);
  const mark = () => sprite()?.querySelector<HTMLElement>("[data-emote]")?.dataset.emote;
  for (let i = 0; i < 3; i++) fireEvent.click(button);
  advance(260);
  expect(mark()).toBe("question");
  advance(540);
  expect(mark()).toBe("bulb");
  advance(800);
  for (let i = 0; i < 3; i++) fireEvent.click(button);
  advance(1300);
  expect(mark()).toBe("sleep");
  advance(970);
  expect(mark()).toBe("question");
  advance(800);
  expect(sprite()).toBeNull();
});

it.each([
  { Portrait: MiaPortrait, sheets: ["reactions", "emotions", "hands", "emotions"], positions: ["0% 100%", "0% 0%", "0% 100%", "0% 50%"] },
  { Portrait: CocoPortrait, sheets: ["breeze", "breeze", "reactions", "emotions"], positions: ["0% 0%", "0% 100%", "0% 100%", "0% 50%"] },
])("keeps $Portrait idle gestures separate from the click order", ({ Portrait, sheets, positions }) => {
  const random = vi.spyOn(Math, "random").mockReturnValue(0);
  const { button, sprite } = mount(false, Portrait);
  const face = button.querySelector<HTMLElement>("span > span")!;
  face.style.backgroundPosition = "100% 0%";
  advance(5000);
  expect(sprite()).toBeNull();
  face.style.backgroundPosition = "50% 50%";
  for (const [i, position] of positions.entries()) {
    if (i === 3) random.mockReturnValue(0.9);
    advance(i === 0 ? 2000 : 8000);
    expect(button.parentElement?.dataset.gesture).toBe("idle");
    expect(sprite()?.style.backgroundPosition).toBe(position);
    expect(sprite()?.style.backgroundImage).toContain(sheets[i]);
    advance(3000);
    expect(sprite()).toBeNull();
  }
  fireEvent.click(button);
  advance(430);
  expect(sprite()?.querySelector("[data-emote=flash]")).toBeTruthy();
});

it("collects rapid taps during a single blink without flashing the camera", () => {
  const { button, sprite } = mount();
  fireEvent.click(button);
  advance(90);
  fireEvent.click(button);
  advance(80);
  expect(sprite()?.style.backgroundPosition).toBe("100% 50%");
  advance(120);
  expect(sprite()?.style.backgroundPosition).toBe("0% 50%");
  advance(190);
  expect(sprite()?.querySelector("[data-emote=notes]")).toBeTruthy();
  advance(800);
  expect(sprite()).toBeNull();
});

it("lowers the camera before bringing up coffee and resets after a pause", () => {
  const { button, sprite } = mount();
  fireEvent.click(button);
  advance(420);
  expect(sprite()?.querySelector("[data-emote=flash]")).toBeTruthy();
  fireEvent.click(button);
  expect(sprite()?.style.backgroundPosition).toBe("50% 0%");
  advance(110);
  expect(sprite()?.style.backgroundPosition).toBe("0% 0%");
  advance(110);
  expect(sprite()?.style.backgroundPosition).toBe("0% 50%");
  advance(1600);
  fireEvent.click(button);
  advance(420);
  expect(sprite()?.querySelector("[data-emote=flash]")).toBeTruthy();
});

it("keeps each reduced-motion response still and does not start idle gestures", () => {
  const { button, sprite } = mount(true);
  for (const name of ["flash", "notes", "glint", "bulb", "sparkles", "hearts", "sleep"]) {
    fireEvent.click(button);
    advance(600);
    expect(sprite()?.querySelector(`[data-emote=${name}]`)).toBeTruthy();
  }
  advance(9000);
  expect(sprite()).toBeNull();
  expect(vi.getTimerCount()).toBe(0);
});

it("waits for a centered gaze before idling and clears pending taps on unmount", () => {
  const { button, sprite } = mount();
  const face = button.querySelector<HTMLElement>("span > span")!;
  face.style.backgroundPosition = "100% 0%";
  advance(8000);
  expect(sprite()).toBeNull();
  face.style.backgroundPosition = "50% 50%";
  for (let i = 0; i < 22 && !sprite(); i++) advance(100);
  expect(button.parentElement?.dataset.gesture).toBe("idle");
  fireEvent.click(button);
  cleanup();
  expect(vi.getTimerCount()).toBe(0);
});

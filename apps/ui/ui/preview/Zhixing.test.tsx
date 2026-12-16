// @vitest-environment jsdom
import { act, cleanup, fireEvent, render } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { Zhixing } from "./Zhixing";

function mount(reduced = false, portrait = false) {
  vi.useFakeTimers();
  vi.stubGlobal("matchMedia", () => ({ matches: reduced }));
  const { getByRole } = render(
    <Zhixing id={portrait ? "memocard-zhixing-portrait" : "memocard-zhixing"} reactions="camera.webp" moments="coffee.webp">
      <button type="button"><span><span style={{ backgroundPosition: "50% 50%" }} /></span>阿迪 Devin</button>
    </Zhixing>,
  );
  const button = getByRole("button");
  return { button, sprite: button.nextElementSibling as HTMLElement };
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it("interrupts a photo with a coffee break and resets after inactivity", () => {
  const { button, sprite } = mount();
  fireEvent.click(button);
  act(() => vi.advanceTimersByTime(300));
  expect(sprite.style.backgroundImage).toContain("camera.webp");
  expect(sprite.querySelector("[data-emote=flash]")).toBeTruthy();
  fireEvent.click(button);
  expect(sprite.querySelector("[data-emote]")).toBeNull();
  act(() => vi.advanceTimersByTime(650));
  expect(sprite.style.backgroundImage).toContain("coffee.webp");
  expect(sprite.style.backgroundPosition).toBe("100% 0%");
  expect(sprite.querySelector("[data-emote=notes]")).toBeTruthy();
  act(() => vi.advanceTimersByTime(1400));
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
  expect(sprite.querySelector("[data-emote]")).toBeNull();
  fireEvent.click(button);
  expect(sprite.style.backgroundImage).toContain("camera.webp");
});

it("shows just the key pose with reduced motion and stops on unmount", () => {
  const { button, sprite } = mount(true);
  fireEvent.click(button);
  expect(sprite.style.backgroundPosition).toBe("50% 0%");
  expect(sprite.querySelector("[data-emote=flash]")).toBeTruthy();
  act(() => vi.advanceTimersByTime(550));
  expect(sprite.style.backgroundPosition).toBe("50% 0%");
  cleanup();
  expect(vi.getTimerCount()).toBe(0);
});

it("switches from a question to an idea as the portrait lights up", () => {
  const { button, sprite } = mount(false, true);
  for (let i = 0; i < 4; i++) fireEvent.click(button);
  advance(300);
  expect(sprite.querySelector("[data-emote=question]")).toBeTruthy();
  advance(340);
  expect(sprite.querySelector("[data-fading] [data-emote=question]")).toBeTruthy();
  advance(420);
  expect(sprite.querySelector("[data-emote=bulb]")).toBeTruthy();
  expect(sprite.querySelector("[data-emote=question]")).toBeNull();
});

it("keeps the sleep mark across frames, then wakes with a question", () => {
  const { button, sprite } = mount();
  for (let i = 0; i < 7; i++) fireEvent.click(button);
  act(() => vi.advanceTimersByTime(750));
  const sleep = sprite.querySelector("[data-emote=sleep]");
  expect(sleep).toBeTruthy();
  act(() => vi.advanceTimersByTime(600));
  expect(sprite.querySelector("[data-emote]")).toBe(sleep);
  act(() => vi.advanceTimersByTime(720));
  expect(sprite.querySelector("[data-emote=question]")).toBeTruthy();
  act(() => vi.advanceTimersByTime(300));
  expect(sprite.querySelector("[data-emote]")).toBeNull();
});

function advance(ms: number) {
  act(() => vi.advanceTimersByTime(ms));
}

it.each([2, 5])("collects %i quick taps without flashing earlier props or symbols", count => {
  const { button, sprite } = mount(false, true);
  for (let i = 0; i < count; i++) {
    fireEvent.click(button);
    advance(150);
    expect(button.parentElement?.dataset.gesture).toBe("click");
    expect(sprite.style.backgroundImage).toContain("portrait-daily");
    expect(sprite.style.backgroundPosition).toBe("50% 50%");
    expect(sprite.querySelector("[data-emote]")).toBeNull();
  }
  advance(820);
  expect(sprite.querySelector("[data-emote]")?.getAttribute("data-emote")).toBe(count === 2 ? "notes" : "sparkles");
});

it("lowers the idle drink before taking a photo and releases the camera on interruption", () => {
  vi.spyOn(Math, "random").mockReturnValue(0);
  const { button, sprite } = mount(false, true);
  const type = "AnimationEvent" in window ? "animationiteration" : "webkitAnimationIteration";
  const blink = Object.assign(new Event(type, { bubbles: true }), {
    animationName: "yubai-blink", elapsedTime: 5,
  });
  fireEvent(button, blink);
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
  advance(5800);
  expect(button.parentElement?.dataset.gesture).toBe("idle");
  expect(sprite.querySelector("[data-emote=notes]")).toBeTruthy();
  fireEvent.click(button);
  expect(sprite.style.backgroundImage).toContain("portrait-lift");
  advance(180);
  expect(sprite.style.backgroundPosition).toBe("50% 50%");
  expect(sprite.querySelector("[data-emote]")).toBeNull();
  advance(480);
  expect(sprite.querySelector("[data-emote=flash]")).toBeTruthy();
  fireEvent.click(button);
  expect(sprite.querySelector("[data-fading] [data-emote=flash]")).toBeTruthy();
  advance(70);
  expect(sprite.style.backgroundImage).toContain("portrait-lift");
  advance(165);
  expect(sprite.style.backgroundPosition).toBe("50% 50%");
  advance(820);
  expect(sprite.querySelector("[data-emote=notes]")).toBeTruthy();
});

it("keeps lowering the camera when more taps arrive and only plays the final request", () => {
  const { button, sprite } = mount(false, true);
  fireEvent.click(button);
  advance(770);
  fireEvent.click(button);
  advance(90);
  fireEvent.click(button);
  expect(sprite.style.backgroundImage).toContain("portrait-lift");
  advance(150);
  expect(sprite.style.backgroundPosition).toBe("50% 50%");
  advance(480);
  expect(sprite.querySelector("[data-emote=glint]")).toBeTruthy();
  advance(1100);
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
  fireEvent.click(button);
  advance(800);
  expect(sprite.querySelector("[data-emote=flash]")).toBeTruthy();
});

it("finishes the pose before looking toward the latest pointer direction", () => {
  const { button, sprite } = mount(false, true);
  const direction = button.querySelector("span > span") as HTMLElement;
  direction.style.backgroundPosition = "0% 50%";
  fireEvent.click(button);
  expect(sprite.style.backgroundImage).toContain("portrait-gaze");
  advance(800);
  direction.style.backgroundPosition = "100% 0%";
  expect(sprite.querySelector("[data-emote=flash]")).toBeTruthy();
  for (let i = 0; i < 60 && !sprite.style.backgroundImage.includes("portrait-gaze"); i++) advance(25);
  expect(sprite.style.backgroundImage).toContain("portrait-gaze");
  expect(sprite.style.backgroundPosition).toBe("100% 0%");
  advance(140);
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
});

it("skips idle turns and avoids repeating either of the last two idle actions", () => {
  vi.spyOn(Math, "random").mockReturnValue(0);
  const { button, sprite } = mount(false, true);
  const direction = button.querySelector("span > span") as HTMLElement;
  direction.style.backgroundPosition = "100% 50%";
  advance(5000);
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
  direction.style.backgroundPosition = "50% 50%";
  advance(5800);
  expect(sprite.querySelector("[data-emote=notes]")).toBeTruthy();
  advance(1500);
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
  advance(8400);
  expect(button.parentElement?.dataset.gesture).toBe("idle");
  expect(sprite.querySelector("[data-emote=question]")).toBeTruthy();
  advance(1400);
  advance(8950);
  expect(sprite.querySelector("[data-emote=hearts]")).toBeTruthy();
});

it("cancels a pending burst on unmount and leaves reduced motion at rest", () => {
  const { button } = mount(false, true);
  fireEvent.click(button);
  cleanup();
  expect(vi.getTimerCount()).toBe(0);
  const reduced = mount(true, true);
  advance(12000);
  expect(reduced.button.parentElement?.dataset.gesture).toBeUndefined();
  expect(vi.getTimerCount()).toBe(0);
});

it.each([true, false])("matches each new gesture to its symbol and cycles back (portrait %s)", portrait => {
  const { button, sprite } = mount(true, portrait);
  for (const symbol of ["flash", "notes", portrait ? "glint" : "rays", "bulb", "sparkles", "hearts", "sleep", "flash"]) {
    fireEvent.click(button);
    expect(sprite.querySelector("[data-emote]")?.getAttribute("data-emote")).toBe(symbol);
  }
});

it("acknowledges a tap with one blink before committing to a prop", () => {
  const { button, sprite } = mount(false, true);
  fireEvent.click(button);
  expect(button.parentElement?.dataset.gaze).toBe("gaze");
  expect(sprite.style.backgroundPosition).toBe("0% 50%");
  advance(55);
  expect(sprite.style.backgroundPosition).toBe("50% 50%");
  fireEvent.click(button);
  advance(95);
  expect(sprite.style.backgroundImage).toContain("portrait-daily");
  expect(sprite.querySelector("[data-emote]")).toBeNull();
  advance(120);
  expect(sprite.style.backgroundImage).toContain("portrait-lift");
});

it.each([1, 2])("returns to tracking promptly after %i tap(s)", count => {
  const { button, sprite } = mount(false, true);
  for (let i = 0; i < count; i++) fireEvent.click(button);
  advance(count === 1 ? 550 : 750);
  expect(sprite.querySelector("[data-emote]")?.getAttribute("data-emote")).toBe(count === 1 ? "flash" : "notes");
  advance(count === 1 ? 620 : 705);
  expect(button.parentElement?.dataset.lowering).toBe("true");
  advance(80);
  expect(button.parentElement?.dataset.gesture).toBeUndefined();
});

it("leads a turn with the eyes and cancels a glance if the pointer comes back", async () => {
  const { button, sprite } = mount(false, true);
  const layer = button.querySelector("span > span") as HTMLElement;
  const move = (position: string) => act(async () => { layer.style.backgroundPosition = position; });
  await move("0% 50%");
  expect(sprite.style.backgroundImage).toContain("portrait-gaze");
  advance(30);
  await move("50% 50%");
  expect(button.parentElement?.dataset.gaze).toBeUndefined();
  await move("100% 50%");
  advance(60);
  expect(sprite.style.backgroundImage).toContain("portrait-turn");
  expect(sprite.style.backgroundPosition).toBe("100% 50%");
  advance(60);
  expect(button.parentElement?.dataset.gaze).toBeUndefined();
});

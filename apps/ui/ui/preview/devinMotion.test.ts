import { expect, it } from "vitest";
import { axis, performanceTrack } from "./devinMotion";

it("lets the eyes lead, reverses continuously and settles back at center", () => {
  const eyes = axis(42), head = axis(15);
  expect(eyes(1, 0.06)).toBeGreaterThan(head(1, 0.06));
  const right = head(1, 0.25);
  expect(head(-1, 1 / 60)).toBeCloseTo(right, 0);
  expect(head(-1, 0.4)).toBeLessThan(-0.94);
  expect(head(0, 0.6)).toBeCloseTo(0, 2);
});

it("waits out a burst of taps before raising the selected prop", () => {
  const track = performanceTrack(0);
  for (let i = 0; i < 5; i++) {
    track.tap(i * 150, false);
    expect(track.sample(i * 150 + 149, true, false).action).toBeUndefined();
  }
  expect(track.sample(820, true, false).action).toBe("peace");
  expect(track.sample(1280, true, false).lift).toBe(1);
});

it("lowers an interrupted camera once, then plays only the most recent request", () => {
  const track = performanceTrack(0);
  track.tap(0, false);
  track.sample(210, true, false);
  track.tap(750, false);
  const lowering = track.sample(850, true, false);
  expect(lowering.action).toBe("photo");
  expect(lowering.lift).toBeLessThan(1);
  track.tap(860, false);
  expect(track.sample(1000, true, false).lift).toBeLessThan(lowering.lift);
  expect(track.sample(1080, true, false).action).toBe("glasses");
  track.tap(3100, false);
  expect(track.sample(3320, true, false).action).toBe("photo");
});

it("shows all seven reduced-motion poses without idle playback", () => {
  const track = performanceTrack(0);
  expect(track.sample(15000, true, true).action).toBeUndefined();
  const order = ["photo", "coffee", "glasses", "idea", "peace", "heart", "sleep", "photo"];
  order.forEach((action, index) => {
    const now = 16000 + index * 1200;
    track.tap(now, true);
    const still = track.sample(now, true, true);
    expect(still.action).toBe(action);
    expect(still.lift).toBe(1);
    expect(track.sample(now + 900, true, true)).toEqual(still);
    expect(track.sample(now + 1100, true, true).action).toBeUndefined();
  });
});

it("only starts idle coffee at center and releases it when the pointer moves", () => {
  const track = performanceTrack(0);
  expect(track.sample(7100, false, false).action).toBeUndefined();
  expect(track.sample(7300, true, false).action).toBe("coffee");
  expect(track.sample(8000, false, false).lift).toBe(1);
  expect(track.sample(8300, false, false).gesture).toBeUndefined();
});

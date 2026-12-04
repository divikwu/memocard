import { expect } from "vitest";

export function waitForAnimations(element: Element, options?: GetAnimationsOptions) {
  // Re-read the active animations because CSS transitions can be replaced or cancelled.
  return expect.poll(() => element.getAnimations(options).some(animation =>
    animation.pending || animation.playState === "running"
  ), { timeout: 5000 }).toBe(false);
}

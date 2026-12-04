import "css.escape";
import { afterEach } from "vitest";

// jsdom does not run CSS animations or lay out scrolling boxes.
if (typeof Element !== "undefined") {
  if (!HTMLElement.prototype.showPopover) {
    // jsdom ships the UA rule that hides closed popovers, but has no top layer.
    const style = document.createElement("style");
    style.textContent = "[popover][data-open]:not([hidden]) { display: block !important; }";
    document.head.append(style);
  }
  // Announcers are document singletons, outside React's test cleanup.
  afterEach(() => document.querySelectorAll("[data-ui-sdk-announcer]").forEach(region => region.remove()));
  CSS.supports ??= () => false;
  // jsdom has no layout boxes for the SDK's keyboard-focus visibility check.
  function visibleInTree(element: Element): boolean {
    const style = getComputedStyle(element);
    if (style.display === "none" || style.visibility === "hidden") return false;
    return !element.parentElement || visibleInTree(element.parentElement);
  }
  Element.prototype.checkVisibility ??= function () {
    if (!this.isConnected || this.closest("[hidden], [inert]")) return false;
    return visibleInTree(this);
  };
  Element.prototype.getAnimations ??= () => [];
  Element.prototype.scrollIntoView ??= () => {};
  if (typeof ResizeObserver === "undefined") {
    Object.defineProperty(globalThis, "ResizeObserver", { configurable: true, writable: true, value: class {
      observe() {}
      unobserve() {}
      disconnect() {}
    } });
  }
  if (typeof IntersectionObserver === "undefined") {
    Object.defineProperty(globalThis, "IntersectionObserver", { configurable: true, writable: true, value: class {
      observe() {}
      unobserve() {}
      disconnect() {}
      takeRecords() { return []; }
    } });
  }
}

import { useLayoutEffect, useRef, useState } from "react";
import { useIOSSurface, type NativeSurface } from "../../src/ios-native";

type Option<T extends string> = { id: T; title: string };

export function IOSInlineSegments<T extends string>({ title, options, value, onChange }: {
  title: string; options: Option<T>[]; value: T; onChange: (id: T) => void;
}) {
  const slot = useRef<HTMLDivElement>(null);
  const [anchor, setAnchor] = useState<NativeSurface["anchor"]>();
  useLayoutEffect(() => {
    const node = slot.current!;
    let frame = 0;
    const measure = () => {
      frame = 0;
      const rect = node.getBoundingClientRect();
      const centerY = rect.y + rect.height / 2;
      const visible = !node.closest("[inert], [hidden]") && (centerY < 0 || centerY >= innerHeight ||
        document.elementFromPoint?.(rect.x + rect.width / 2, centerY) === node);
      const next = visible ? { x: rect.x + window.scrollX, y: rect.y + window.scrollY, width: rect.width, height: rect.height } : undefined;
      setAnchor(prev => prev?.x === next?.x && prev?.y === next?.y && prev?.width === next?.width && prev?.height === next?.height ? prev : next);
    };
    const schedule = () => { if (!frame) frame = requestAnimationFrame(measure); };
    const resize = new ResizeObserver(schedule);
    resize.observe(node);
    const content = node.closest(".web-page-content");
    if (content) resize.observe(content);
    // Notices above the slot and Web popovers can move or cover the native control.
    const changes = new MutationObserver(schedule);
    changes.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["inert", "hidden", "data-open", "class"] });
    window.addEventListener("resize", schedule);
    measure();
    return () => {
      changes.disconnect();
      resize.disconnect();
      window.removeEventListener("resize", schedule);
      cancelAnimationFrame(frame);
    };
  }, []);
  useIOSSurface("page-segments", {
    kind: "chrome", title, anchor,
    sections: [{ id: "segments", actions: options.map(option => ({ ...option, selected: option.id === value })) }],
  }, id => {
    const option = options.find(option => option.id === id);
    if (option) onChange(option.id);
  });
  return <div ref={slot} className="ios-inline-segments" aria-hidden="true" />;
}

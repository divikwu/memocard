import { useEffect, useRef, useState } from "react";
import type { Editor } from "@tiptap/react";
import { PropertyPopover, PropertyPopoverContent } from "./property-popover";
import { updateCallout } from "../../src/rich-callout";
import type { CalloutIconTarget } from "../../src/rich-callout-view";
import { EmojiPicker } from "./tag-navigation-editor";
import "./sidebar.css";

export function CalloutIconPicker({ editor, target, onClose }: { editor: Editor; target: CalloutIconTarget; onClose: () => void }) {
  const keyboard = useRef(false);
  const [error, setError] = useState("");
  useEffect(() => {
    // A block-menu action uses its persistent grip only as the popup anchor.
    if (target.anchor.getAttribute("aria-haspopup") !== "dialog") return;
    target.anchor.setAttribute("aria-expanded", "true"); return () => target.anchor.setAttribute("aria-expanded", "false");
  }, [target]);
  function focusTarget() {
    if (target.anchor.isConnected && !target.anchor.hidden) return target.anchor;
    return editor.isDestroyed ? null : editor.view.dom;
  }
  function close(restoreFocus: boolean) {
    onClose();
    if (restoreFocus) requestAnimationFrame(() => focusTarget()?.focus({ preventScroll: true }));
  }
  function apply(icon: string | null) {
    const pos = target.getPos();
    if (!editor.isEditable || !target.anchor.isConnected || pos === undefined || editor.state.doc.nodeAt(pos)?.type.name !== "aside") { setError("标注已变化，请关闭后重新打开。"); return; }
    updateCallout(editor, pos, { icon }); close(keyboard.current);
  }
  const pos = target.getPos();
  const selected = pos === undefined ? "" : String(editor.state.doc.nodeAt(pos)?.attrs.icon ?? "");
  return <PropertyPopover open onOpenChange={(open, details) => { if (!open) close(details.reason === "escape-key"); }}><PropertyPopoverContent anchor={target.anchor} align="start" sideOffset={4} collisionPadding={12} aria-label="编辑标注图标" className="ui-rich-ui callout-icon-picker" initialFocus="none" finalFocus={document.documentElement.dataset.uiInputModality !== "keyboard" ? "none" : focusTarget}
    onKeyDownCapture={() => { keyboard.current = true; }} onPointerDownCapture={() => { keyboard.current = false; }}>
    <EmojiPicker selected={selected} disabled={!editor.isEditable} autoFocus onSelect={emoji => apply(emoji || null)} />{error && <p role="alert" className="mt-2 text-sm text-error">{error}</p>}
  </PropertyPopoverContent></PropertyPopover>;
}

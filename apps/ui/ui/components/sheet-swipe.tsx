import { useCallback } from "react";
import { DialogClose } from "@ui-sdk/react/dialog";
import { useIsMobile } from "../hooks/use-mobile";
import { installSheetSwipe } from "../../src/sheet-swipe";
import "./sheet-swipe.css";

export default function SheetSwipe({ disabled, close: Close = DialogClose }: { disabled: boolean; close?: typeof DialogClose }) {
  const isMobile = useIsMobile();
  const attach = useCallback((button: HTMLButtonElement | null) => button ? installSheetSwipe(button.parentElement!, () => button.click(), disabled) : undefined, [disabled]);
  return isMobile ? <><div data-slot="sheet-handle" aria-hidden="true" /><Close ref={attach} hidden disabled={disabled} /></> : null;
}

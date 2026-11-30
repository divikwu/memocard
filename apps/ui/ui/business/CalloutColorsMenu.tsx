import { Suspense } from "react";
import type { Editor } from "@tiptap/react";
import { DropdownMenuGroup, DropdownMenuLabel, DropdownMenuSub, DropdownMenuSubContent, DropdownMenuSubTrigger } from "../components/dropdown-menu";
import { recoverableLazy } from "../components/recoverable-lazy";
import { richIcons } from "./rich-icons";

const CalloutColorOptions = recoverableLazy(() => import("./CalloutColorOptions"), "标注颜色");

export function CalloutColorsMenu(props: { editor: Editor; pos: number; onClose: () => void }) {
  return <DropdownMenuSub>
    <DropdownMenuSubTrigger><richIcons.Highlighter aria-hidden="true" /><span>颜色</span></DropdownMenuSubTrigger>
    <DropdownMenuSubContent sideOffset={6} alignOffset={-5} className="ui-rich-ui rich-block-menu rich-callout-colors" aria-label="标注颜色">
      <Suspense fallback={<DropdownMenuGroup><DropdownMenuLabel>正在加载颜色…</DropdownMenuLabel></DropdownMenuGroup>}><CalloutColorOptions {...props} /></Suspense>
    </DropdownMenuSubContent>
  </DropdownMenuSub>;
}

import TextSmallcapsIcon from "@hugeicons/core-free-icons/TextSmallcapsIcon";
import TextFontIcon from "@hugeicons/core-free-icons/TextFontIcon";
import { HugeiconsIcon } from "@hugeicons/react";
import {
  DropdownMenuCheckboxItem, DropdownMenuLabel, DropdownMenuRadioGroup, DropdownMenuRadioItem,
  DropdownMenuSeparator, DropdownMenuSub, DropdownMenuSubContent, DropdownMenuSubTrigger,
} from "../components/dropdown-menu";
import { useSlidingHover } from "../components/sliding-hover";
import { getPreviewFont } from "../preview-fonts";
import { noteFontChoices, type NoteFont, type useNoteAppearance } from "./note-appearance";
import { applyAppearanceStyles } from "./appearance/appearance-styles";
import menuStyles from "./NoteAppearanceMenu.css?inline";

if (typeof document !== "undefined") applyAppearanceStyles("note-appearance-menu", menuStyles);

function FontChoices({ label, value, onChange }: { label: string; value: NoteFont; onChange: (font: NoteFont) => void }) {
  const hover = useSlidingHover("x");
  return <DropdownMenuRadioGroup className="grid gap-1 py-1" value={label + value} onValueChange={next => onChange(next.slice(label.length) as NoteFont)}>
    <DropdownMenuLabel className="py-1">{label}</DropdownMenuLabel>
    <div className="ui-slide-hover web-note-font-choices grid grid-cols-3 gap-1" {...hover} onKeyDownCapture={hover.onPointerLeave}>
      {noteFontChoices.map(choice => <DropdownMenuRadioItem key={choice.value} value={label + choice.value} closeOnSelect={false}
        onReselect={() => onChange(choice.value)} className="web-note-font-choice flex-col gap-2 px-1 py-3 text-xs">
        <span className="text-2xl leading-none" aria-hidden="true" style={{ fontFamily: getPreviewFont(choice.value).fontFamily }}>Ag</span>
        {choice.label}
      </DropdownMenuRadioItem>)}
    </div>
  </DropdownMenuRadioGroup>;
}

export function NoteAppearanceMenu({ appearance, mobile }: { appearance: ReturnType<typeof useNoteAppearance>; mobile: boolean }) {
  const { value, save, error } = appearance;
  return <DropdownMenuSub>
    <DropdownMenuSubTrigger><HugeiconsIcon icon={TextFontIcon} strokeWidth={2} aria-hidden="true" />外观和布局</DropdownMenuSubTrigger>
    <DropdownMenuSubContent aria-label="外观和布局" side={mobile ? "bottom" : "left"} align={mobile ? "end" : "start"} sideOffset={4} className="w-72 max-w-[calc(100dvw-1.5rem)] p-2">
      <FontChoices label="标题字体" value={value.headingFont} onChange={headingFont => save({ headingFont })} />
      <FontChoices label="正文字体" value={value.bodyFont} onChange={bodyFont => save({ bodyFont })} />
      <DropdownMenuSeparator />
      <DropdownMenuCheckboxItem value="small-text" checked={value.smallText} onCheckedChange={checked => save({ size: checked ? "14" : "16" })} closeOnSelect={false} aria-description="开启为 14 px，关闭为 16 px" className="web-note-small-text group/small-text pr-2">
        <HugeiconsIcon icon={TextSmallcapsIcon} strokeWidth={2} aria-hidden="true" />小字号
        <span aria-hidden="true" className="ml-auto flex h-5 w-9 shrink-0 items-center rounded-full bg-track p-0.5 group-data-checked/small-text:bg-accent-bg">
          <span className="size-4 rounded-full bg-white shadow-control transition-transform duration-fast-min ease-standard group-data-checked/small-text:translate-x-4 group-data-checked/small-text:bg-switch-checked" />
        </span>
      </DropdownMenuCheckboxItem>
      {error && <p className="px-2 py-1.5 text-xs text-error" role="status">无法保存此笔记的外观设置。</p>}
    </DropdownMenuSubContent>
  </DropdownMenuSub>;
}

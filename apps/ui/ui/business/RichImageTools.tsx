import { useRef, useState } from "react";
import { useEditorState, type Editor } from "@tiptap/react";
import { HugeiconsIcon } from "@hugeicons/react";
import ArrowLeft01Icon from "@hugeicons/core-free-icons/ArrowLeft01Icon";
import ArrowRight01Icon from "@hugeicons/core-free-icons/ArrowRight01Icon";
import ColumnInsertIcon from "@hugeicons/core-free-icons/ColumnInsertIcon";
import RowInsertIcon from "@hugeicons/core-free-icons/RowInsertIcon";
import SubtitleIcon from "@hugeicons/core-free-icons/SubtitleIcon";
import { adjacentImage, applyImageTransaction, imageIndex, imageMoveTransaction, imageRow, setImageWidths, splitImageRow } from "../../src/rich-image-layout";
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuSeparator, DropdownMenuTrigger } from "../components/dropdown-menu";
import { Button } from "../components/button";
import { ActionGroup, useMobileActionGroup } from "../components/action-group";
import { richIcons } from "./rich-icons";

export function RichImageTools({ editor, getPos, alt, onEditCaption }: { editor: Editor; getPos: () => number | undefined; alt: string; onEditCaption: () => void }) {
  const [open, setOpen] = useState(false);
  const captionAction = useRef(false);
  const mobileActions = useMobileActionGroup();
  const { editable } = useEditorState({ editor, selector: ({ editor }) => ({ editable: editor.isEditable, doc: open ? editor.state.doc : null }) });
  if (!editable) return null;
  const pos = getPos(), row = pos == null ? null : imageRow(editor, pos), index = row && pos != null ? imageIndex(row, pos) : -1;
  const grouped = !!row && row.images.length > 1;
  const hasCaption = !!row?.images[index]?.attrs.caption;
  const legacyCaption = !hasCaption && !grouped && !!row?.caption?.content.size;
  const previous = pos == null ? null : adjacentImage(editor, pos, -1), next = pos == null ? null : adjacentImage(editor, pos, 1);
  const join = (target: number | null, side: "left" | "right") => pos != null && target != null ? imageMoveTransaction(editor, pos, target, side) : null;
  const move = (direction: -1 | 1) => {
    if (!row || index < 0 || pos == null) return;
    const target = pos + (direction < 0 ? -row.images[index - 1].nodeSize : row.images[index].nodeSize);
    applyImageTransaction(editor, imageMoveTransaction(editor, pos, target, direction < 0 ? "left" : "right"));
  };
  const columns = <HugeiconsIcon icon={ColumnInsertIcon} aria-hidden="true" strokeWidth={2} />;
  const rows = <HugeiconsIcon icon={RowInsertIcon} aria-hidden="true" strokeWidth={2} />;
  return <ActionGroup size={mobileActions ? "default" : "compact"} className="rich-image-tools" contentEditable={false} data-open={open || undefined} aria-label="图片操作">
    <DropdownMenu open={open} onOpenChange={nextOpen => { if (nextOpen) captionAction.current = false; setOpen(nextOpen); }}
      onOpenChangeComplete={nextOpen => {
        if (nextOpen || !captionAction.current) return;
        const current = getPos();
        const activeRow = current == null ? null : imageRow(editor, current);
        if (legacyCaption && activeRow?.images.length === 1 && activeRow.caption?.content.size) {
          editor.chain().setTextSelection(activeRow.pos + activeRow.node.nodeSize - 2).scrollIntoView().run();
          editor.view.focus();
        } else onEditCaption();
      }}>
      <DropdownMenuTrigger render={<Button type="button" variant="ghost" size="icon" aria-label={`图片布局 ${alt}`} data-ui-tooltip="图片布局" />}><richIcons.MoreHorizontal aria-hidden="true" /></DropdownMenuTrigger>
      <DropdownMenuContent side="bottom" align="end" sideOffset={6} className="ui-rich-ui rich-block-menu" aria-label="图片布局" finalFocus={captionAction.current ? "none" : "trigger"}>
        {row && <DropdownMenuItem onSelect={() => { captionAction.current = true; }}><HugeiconsIcon icon={SubtitleIcon} strokeWidth={2} aria-hidden="true" />{hasCaption || legacyCaption ? "编辑图注" : "添加图注"}</DropdownMenuItem>}
        <DropdownMenuItem disabled={!join(previous, "right")} onSelect={() => applyImageTransaction(editor, join(previous, "right"))}>{columns}与上一行并排</DropdownMenuItem>
        <DropdownMenuItem disabled={!join(next, "left")} onSelect={() => applyImageTransaction(editor, join(next, "left"))}>{columns}与下一行并排</DropdownMenuItem>
        <DropdownMenuSeparator />
        <DropdownMenuItem disabled={!grouped || index <= 0} onSelect={() => move(-1)}><HugeiconsIcon icon={ArrowLeft01Icon} aria-hidden="true" strokeWidth={2} />向左移动</DropdownMenuItem>
        <DropdownMenuItem disabled={!grouped || !row || index >= row.images.length - 1} onSelect={() => move(1)}><HugeiconsIcon icon={ArrowRight01Icon} aria-hidden="true" strokeWidth={2} />向右移动</DropdownMenuItem>
        <DropdownMenuItem disabled={!grouped} onSelect={() => { if (row) setImageWidths(editor, row.pos, row.images.map(() => 1)); }}>{columns}等宽排列</DropdownMenuItem>
        <DropdownMenuSeparator />
        <DropdownMenuItem disabled={!grouped} onSelect={() => { if (pos != null) splitImageRow(editor, pos, true); }}>{rows}移到独立一行</DropdownMenuItem>
        <DropdownMenuItem disabled={!grouped} onSelect={() => { if (pos != null) splitImageRow(editor, pos); }}>{rows}全部拆为单行</DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  </ActionGroup>;
}

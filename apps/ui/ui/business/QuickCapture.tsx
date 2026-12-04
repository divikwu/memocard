import { recoverableLazy } from "../components/recoverable-lazy";
import { isIOSNative } from "../../src/ios-native";
import { Suspense, useLayoutEffect, useMemo, useRef } from "react";
import { EditorContent, type Editor } from "@tiptap/react";
import { HugeiconsIcon } from "@hugeicons/react";
import Add01Icon from "@hugeicons/core-free-icons/Add01Icon";
import ArrowUpRight01Icon from "@hugeicons/core-free-icons/ArrowUpRight01Icon";
import Cancel01Icon from "@hugeicons/core-free-icons/Cancel01Icon";
import FolderOpenIcon from "@hugeicons/core-free-icons/FolderOpenIcon";
import { Tag01Icon } from "./tag-01-icon";
import ImageAdd01Icon from "@hugeicons/core-free-icons/ImageAdd01Icon";
import Loading03Icon from "@hugeicons/core-free-icons/Loading03Icon";
import TelegramIcon from "@hugeicons/core-free-icons/TelegramIcon";
import Tick02Icon from "@hugeicons/core-free-icons/Tick02Icon";
import { useQuickCapture, type QuickCaptureProps } from "../../src/hooks/use-quick-capture";
import { useCaptureEditor, type CaptureEditorProps } from "../../src/capture-editor";
import { useRichTagSuggestions } from "../../src/hooks/use-rich-tag-suggestions";
import { useTagPreferences } from "../../src/hooks/use-tag-preferences";
import { hasCapture } from "../../src/quick-capture-draft";
import { assetUrl } from "../../src/urls";
import { Button } from "../components/button";
import { CreateButton } from "./CreateButton";
import { TagOptionLabel, TagOptionSettings } from "./TagOption";
import { ActionGroup, useMobileActionGroup } from "../components/action-group";
import { Input } from "../components/input";
import { InputGroup, InputGroupAddon, InputGroupButton } from "../components/input-group";
import { useScrollOverflow } from "../hooks/use-scroll-overflow";
import { Popover, PopoverContent, PopoverTrigger } from "../components/popover";
import { Sheet, SheetCloseButton, SheetContent, SheetDescription, SheetHeader, SheetTitle, SheetTrigger } from "../components/sheet";
import "./QuickCaptureLayout.css";
import "./QuickCapture.css";
const VaultImage = recoverableLazy(() => import("./NoteMarkdown").then(module => ({ default: module.VaultImage })), "图片");

export type { QuickCaptureHandle, QuickCaptureMemory, QuickCaptureProps } from "../../src/hooks/use-quick-capture";

const icons = { add: Add01Icon, send: TelegramIcon, continue: ArrowUpRight01Icon, close: Cancel01Icon, folder: FolderOpenIcon, tag: Tag01Icon, image: ImageAdd01Icon, loading: Loading03Icon, check: Tick02Icon };
function Icon({ name, className }: { name: keyof typeof icons; className?: string }) { return <HugeiconsIcon icon={icons[name]} aria-hidden="true" strokeWidth={2} className={className || "size-4 shrink-0"} />; }

export function QuickCapture(props: QuickCaptureProps & { draftLabel?: string }) {
  const mobileActions = useMobileActionGroup();
  const { preferences } = useTagPreferences(props.vaultId);
  const { tags: options, canImage, onContinue, draftCount = 0, draftLabel = "保留草稿", onOpenDrafts, docked = false, active = true } = props;
  const { offerLegacy, importLegacy, expanded, setExpanded, sheetViewport, capture, captureCurrent, draftError, restoreFailed, recordedLocally, busy, error, tagQuery, setTagQuery, tagPickerOpen, setTagPickerOpen, textarea, editorRef, working, continuing, blocked, canRecord, record, continueInPage, image, changeCapture, retryProtection, toggleTag, normalized, known, matches, isMobile } = useQuickCapture(props);
  const [, setTagOptions] = useScrollOverflow(`${matches.length}:${tagQuery}`);
  const savedTags = new Set(options);
  if (isIOSNative) return null;
  const form = <form className="ui-quick-capture" aria-label="快速输入" aria-busy={busy} onSubmit={event => { event.preventDefault(); void record(); }}>
    <InputGroup className="ui-capture-group border-transparent bg-surface shadow-flat">
      <CaptureEditor value={capture.text} tags={options} resetKey={capture.id} disabled={blocked} field={textarea} editorRef={editorRef} onChange={text => changeCapture({ ...captureCurrent.current, text })} onSave={() => void record()} />
      {capture.images.length > 0 && <div className="ui-capture-images" aria-label="待记录的图片">{capture.images.map((image, index) => {
        const source = assetUrl(image.markdownPath, capture.relativePath);
        return <div className="ui-capture-image" key={image.relativePath}>{source && <Suspense fallback={<span role="status" className="text-xs text-secondary">正在读取图片…</span>}><VaultImage source={source} alt={`待记录图片 ${index + 1}`} interactive={!blocked} /></Suspense>}<Button type="button" size="icon-xs" variant="secondary" disabled={blocked} aria-label={`移除图片 ${index + 1}`} onClick={() => { const current = captureCurrent.current; changeCapture({ ...current, images: current.images.filter((_, item) => item !== index) }); }}><Icon name="close" /></Button></div>;
      })}</div>}
      <InputGroupAddon align="block-end" className="ui-capture-footer">
        <Popover open={tagPickerOpen} onOpenChange={setTagPickerOpen}><PopoverTrigger render={<InputGroupButton size="sm" className="ui-capture-tool" disabled={blocked} aria-label="选择标签" />}><Icon name="tag" /><span>标签</span></PopoverTrigger>
          <PopoverContent align="start" className="ui-capture-tag-picker" aria-label="选择标签" finalFocus={() => textarea.current}>
            <Input aria-label="搜索或新建标签" placeholder="搜索或新建标签" value={tagQuery} disabled={blocked} onChange={event => setTagQuery(event.target.value)} />
            <div ref={setTagOptions} className="ui-capture-tag-options">
              {matches.map(tag => <div key={tag} className="ui-capture-tag-row">
                <Button type="button" variant="ghost" size="sm" className="ui-capture-tag-option" disabled={blocked} aria-pressed={capture.tags.includes(tag)} onClick={() => toggleTag(tag)}>
                  <TagOptionLabel tag={tag} icon={preferences.icons[tag]} />{capture.tags.includes(tag) && <Icon name="check" />}
                </Button>
                {savedTags.has(tag) && <TagOptionSettings tag={tag} vaultId={props.vaultId} disabled={blocked} className="ui-capture-tag-more" />}
              </div>)}
              {normalized && !known.includes(normalized) && <div className="pt-1"><CreateButton className="ui-capture-create-tag h-auto min-h-element-md max-w-full whitespace-normal py-1.5 text-start" disabled={blocked} onClick={() => { toggleTag(normalized); setTagQuery(""); }}><span className="min-w-0 wrap-anywhere">新建标签 {normalized}</span></CreateButton></div>}
              {!known.length && !tagQuery && <p>输入名称，创建第一个标签。</p>}
            </div>
          </PopoverContent>
        </Popover>
        <InputGroupButton size="sm" className="ui-capture-tool" disabled={blocked || !canImage} aria-label="添加图片" onClick={() => void image()}><Icon name="image" /><span>图片</span></InputGroupButton>
        <InputGroupButton type="submit" variant="default" size="sm" className="ui-capture-submit" disabled={!canRecord} aria-label={busy ? "处理中" : "记录"}><Icon name={busy ? "loading" : "send"} className={busy ? "size-4 animate-spin motion-reduce:animate-none" : undefined} /><span>{busy ? "处理中" : "记录"}</span></InputGroupButton>
      </InputGroupAddon>
    </InputGroup>
    {offerLegacy && <Button type="button" variant="outline" disabled={blocked} onClick={importLegacy}>将旧版快速草稿恢复到当前库</Button>}
    {draftCount > 0 && onOpenDrafts && <div className="ui-capture-drafts"><Button type="button" variant="ghost" size="sm" disabled={docked && busy} onClick={() => { if (docked) setExpanded(false); onOpenDrafts(); }}><Icon name="folder" />{`${draftLabel}（${draftCount}）`}</Button></div>}
    {docked && isMobile && onContinue && <Button type="button" variant="outline" className="ui-capture-continue" disabled={blocked || restoreFailed} onClick={() => void continueInPage()}><Icon name="continue" />切换为页面</Button>}
    {error && <p role="alert" className="ui-capture-error">{error}</p>}
    {isMobile && <div className="ui-capture-save-status" role="status" aria-live="polite" aria-atomic="true">{draftError ? <><span className="text-error">{recordedLocally ? "记录已保存，临时草稿未清除。" : draftError}</span><Button type="button" variant="ghost" size="sm" disabled={blocked} onClick={retryProtection}>{restoreFailed ? "重试恢复草稿" : recordedLocally ? "重试清理草稿" : "重试草稿保护"}</Button></> : recordedLocally ? "已保存到本机" : null}</div>}
  </form>;
  if (!docked) return form;
  const entry = <SheetTrigger render={<Button type="button" variant={mobileActions ? "ghost" : "outline"} className="ui-capture-entry mobile-capture-entry" disabled={blocked} aria-label="打开快速记录" />}><Icon name="add" /><span className="min-w-0 truncate">{capture.text.trim() || (hasCapture(capture) ? "继续未完成的记录…" : "记下此刻的想法…")}</span></SheetTrigger>;
  return <Sheet open={expanded && active} onOpenChange={(open, details) => { if (working.current) details.cancel(); else { if (open) continuing.current = false; setExpanded(open); } }}>
    {mobileActions ? <ActionGroup size="lg" className="ui-capture-entry-group w-full">{entry}</ActionGroup> : entry}
    <SheetContent side="bottom" className="ui-capture-sheet" style={sheetViewport ?? undefined} initialFocus={() => textarea.current} finalFocus={continuing.current ? "none" : "trigger"} showCloseButton={false} swipeToClose swipeDisabled={busy}>
      <SheetHeader className="flex-row items-center justify-between p-0"><div><SheetTitle>快速记录</SheetTitle><SheetDescription className="sr-only">记录文字、标签或图片；草稿在本机保护。</SheetDescription></div><SheetCloseButton disabled={busy} aria-label="收起快速记录" /></SheetHeader>
      {form}
    </SheetContent>
  </Sheet>;
}

function CaptureEditor(props: CaptureEditorProps) {
  const host = useRef<HTMLDivElement>(null);
  const editor = useCaptureEditor({ ...props, className: "ui-capture-editor-content" });
  return <div ref={host} className="ui-capture-editor" data-empty={!props.value || undefined}><EditorContent editor={editor} />{editor && !props.disabled && <CaptureSuggestions editor={editor} names={props.tags} host={host} />}</div>;
}

function CaptureSuggestions({ editor, names: providedNames, host }: { editor: Editor; names: string[]; host: React.RefObject<HTMLDivElement | null> }) {
  const { active, index, listId, names, options, choose } = useRichTagSuggestions(editor, providedNames, host);
  const list = useRef<HTMLDivElement>(null);
  const anchor = useMemo(() => active && ({
    contextElement: editor.view.dom,
    getBoundingClientRect() {
      const {left, right, top, bottom} = editor.view.coordsAtPos(editor.state.selection.from);
      return new DOMRect(left, top, Math.max(1, right - left), bottom - top);
    },
  }), [active, editor]);
  useLayoutEffect(() => {
    const panel = list.current;
    const selected = panel?.querySelector('[aria-selected="true"]');
    if (!panel || !selected) return;
    const item = selected.getBoundingClientRect();
    const bounds = panel.getBoundingClientRect();
    if (item.bottom > bounds.bottom) panel.scrollTop += item.bottom - bounds.bottom;
    else if (item.top < bounds.top) panel.scrollTop -= bounds.top - item.top;
  }, [index, active]);
  if (!anchor) return null;
  return <Popover open><PopoverContent ref={list} anchor={anchor} align="start" collisionPadding={8} initialFocus="none" finalFocus="none" id={listId} role="listbox" aria-label="标签建议" className="ui-capture-suggestions">{options.length ? options.map((name, item) => <Button key={name} role="option" tabIndex={-1} id={`${listId}-${item}`} aria-selected={item === index} type="button" size="sm" variant="ghost" className={item === index ? "bg-muted" : ""} onMouseDown={event => event.preventDefault()} onClick={() => choose(name)}><span>#{name}</span>{!names.includes(name) && <span className="text-xs text-secondary">新标签</span>}</Button>) : <p className="text-xs text-secondary">输入标签名称，空格结束</p>}</PopoverContent></Popover>;
}

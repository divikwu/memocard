import type { ComponentType, ComponentProps, SVGProps } from "react";
import PropertyOptionList, { InlineCombobox } from './PropertyOptionList';
import { PropertyOptionsLoading } from './PropertyOptionsLoading';
import { PropertyOptionsFailure } from './PropertyOptionsFailure';
import type { TagVirtualizer } from './VirtualTagOptions';
import { Suspense, memo, useCallback, useEffect, useId, useMemo, useRef, useState } from 'react';
import { recoverableLazy, retryableImport } from '@ui/components/recoverable-lazy';
import { createComboboxController, ComboboxChip, ComboboxChipRemove, ComboboxChips, ComboboxInput, ComboboxItem } from '@ui-sdk/react/combobox';
import { cn } from '@ui/lib/utils';
import { request, errorMessage } from './bridge';
import { normalizePropertyTag, tagKey } from './inline-tags';
import { useTagColorVault } from './TagColorProvider';
import { useTagPreferences } from './hooks/use-tag-preferences';

let cachedTags: {binding:string; tags:string[]; expires:number} | undefined;
let tagRevision = 0;
function invalidatePropertyTagSuggestions() { cachedTags = undefined; tagRevision++; }
if (typeof window !== 'undefined') {
  const invalidate = (event:Event) => {
    const type = (event as CustomEvent<{type?:string}>).detail?.type;
    if (type === 'notesChanged' || type === 'statusChanged' || type === 'tagsChanged') invalidatePropertyTagSuggestions();
  };
  window.addEventListener('memocard:event',invalidate);
  import.meta.hot?.dispose(() => window.removeEventListener('memocard:event',invalidate));
}

type View = {
  TagOptionLabel: ComponentType<ComponentProps<typeof import("@ui/business/TagOption")["TagOptionLabel"]>>;
  TagOptionSettings: ComponentType<ComponentProps<typeof import("@ui/business/TagOption")["TagOptionSettings"]>>;
  X: ComponentType<Omit<SVGProps<SVGSVGElement>, "strokeWidth"> & { size?: number; strokeWidth?: number }>;
  Button: ComponentType<Omit<ComponentProps<typeof import("@ui/components/button")["Button"]>, "render">>;
  Skeleton: ComponentType<{className?:string}>;
  Tooltip: ComponentType<ComponentProps<typeof import("@ui/components/tooltip")["Tooltip"]>>;
  TooltipContent: ComponentType<ComponentProps<typeof import("@ui/components/tooltip")["TooltipContent"]>>;
  TooltipProvider: ComponentType<ComponentProps<typeof import("@ui/components/tooltip")["TooltipProvider"]>>;
  TooltipTrigger: ComponentType<ComponentProps<typeof import("@ui/components/tooltip")["TooltipTrigger"]>>;
};

export function createTagPropertyEditor(view: View) {
  const { TagOptionLabel, TagOptionSettings, X, Button, Skeleton, Tooltip, TooltipContent, TooltipProvider, TooltipTrigger } = view;
  const TagOption = memo(function TagOption({tag,icon,vaultId,index,count,creating,disabled,onChangeTag}: {tag:string;icon?:string;vaultId:string | null;index:number;count:number;creating:boolean;disabled:boolean;onChangeTag?: (from:string,to:string | null)=>Promise<void>}) {
    return <div className="note-tag-option-row">
      <ComboboxItem value={tag} disabled={disabled} data-tag={encodeURIComponent(tag)} className="note-tag-option" aria-setsize={count} aria-posinset={index+1} aria-label={creating ? `新建标签 ${tag}` : `属性标签 ${tag}`}>
        {creating && <span>新建</span>}
        <TagOptionLabel tag={tag} icon={icon} />
      </ComboboxItem>
      {!creating && <TagOptionSettings tag={tag} vaultId={vaultId} disabled={disabled} className="note-tag-color-trigger shrink-0" onChangeTag={onChangeTag} />}
    </div>;
  });
const VirtualTagOptions = recoverableLazy(retryableImport('tag-options', () => import('./VirtualTagOptions')), '标签列表');

function TagPropertyEditor({ tags: propertyValues, bodyTags: bodyValues = [], vaultBinding, busy, error, onSave, onLocateTag, onChangeTag }: { tags:string[]; bodyTags?:string[]; vaultBinding?:string; busy:boolean; error:string; onSave:(tags:string[])=>Promise<void>; onLocateTag?:(tag:string)=>void; onChangeTag?:(from:string,to:string | null)=>Promise<void> }) {
  const vaultId = useTagColorVault();
  const { preferences } = useTagPreferences(vaultId);
  const tags = [...new Set(propertyValues.map(tagKey))];
  const bodyTags = useMemo(() => [...new Set(bodyValues.map(tagKey))], [bodyValues]);
  const tooltipId = useId();
  const [selected, setSelected] = useState(tags);
  const propertyKey = JSON.stringify(tags);
  const propertyRevision = useRef({ key: propertyKey, revision: 0 });
  if (propertyRevision.current.key !== propertyKey) propertyRevision.current = { key: propertyKey, revision: propertyRevision.current.revision + 1 };
  useEffect(() => { setSelected(JSON.parse(propertyKey)); }, [propertyKey]);
  const [query, setQuery] = useState('');
  const [loadedOptions, setLoadedOptions] = useState<{binding:string | undefined; tags:string[]}>();
  const options = loadedOptions?.binding === vaultBinding ? loadedOptions?.tags : undefined;
  const [revision, setRevision] = useState(0);
  const changeTag = useCallback(async (from:string,to:string | null) => {
    try { await onChangeTag?.(from, to); }
    finally { invalidatePropertyTagSuggestions(); setRevision(value => value + 1); }
  }, [onChangeTag]);
  const [loading, setLoading] = useState(true);
  const [suggestionError, setSuggestionError] = useState('');
  const [pending, setPending] = useState(false);
  const saving = useRef(false);
  const input = useRef<HTMLInputElement>(null);
  const virtualizer = useRef<TagVirtualizer>(null);
  const [controller] = useState(() => createComboboxController<string, true>());
  useEffect(() => {
    let active = true;
    if (vaultBinding && cachedTags?.binding === vaultBinding && cachedTags.expires > Date.now()) {
      setLoadedOptions({binding:vaultBinding, tags:cachedTags.tags}); setLoading(false); setSuggestionError('');
      return;
    }
    const requestedRevision = tagRevision;
    setLoading(true); setSuggestionError('');
    void request<{tags:{name:string}[]}>('listTags', {flat: true, ...(vaultBinding ? {vaultBinding} : {})}).then(result => {
      if (!active) return;
      const tags = result.tags.map(tag => tagKey(tag.name));
      if (vaultBinding && requestedRevision === tagRevision) cachedTags = {binding:vaultBinding,tags,expires:Date.now()+15_000};
      setLoadedOptions({binding:vaultBinding, tags});
    }).catch(cause => { if (active) setSuggestionError(errorMessage(cause)); }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [revision,vaultBinding]);
  const normalized = normalizePropertyTag(query);
  const search = tagKey(query.trim().replace(/^#/, ''));
  const picked = useMemo(() => new Set([...selected, ...bodyTags]), [selected,bodyTags]);
  const known = useMemo(() => new Set([...picked, ...(options ?? [])]), [picked,options]);
  const matches = [...known].filter(tag => !picked.has(tag) && tag.includes(search));
  const create = options && normalized && !normalized.includes("/") && !known.has(normalized) ? normalized : null;
  const candidates = create ? [create, ...matches] : matches;
  const virtualized = candidates.length > 100;
  const firstMatch = candidates[0];
  // In a windowed list, registration order can differ from visible result order.
  useEffect(() => {
    if (query && virtualized && firstMatch) controller.highlight(firstMatch);
  }, [query, virtualized, firstMatch, controller]);
  const bodyOnly = [...new Set(bodyTags)].filter(tag => !selected.includes(tag));
  const disabled = busy || pending;
  async function save(next:string[]) {
    if (disabled || saving.current) return;
    saving.current = true; setPending(true);
    const revision = propertyRevision.current.revision;
    try {
      await onSave(next);
      invalidatePropertyTagSuggestions();
      if (revision === propertyRevision.current.revision) { setSelected(next); input.current?.focus(); }
      setLoadedOptions(previous => previous && previous.binding === vaultBinding
        ? {...previous, tags:[...new Set([...previous.tags, ...next])]}
        : previous);
      if (next.length > selected.length) setQuery('');
    }
    catch { /* The parent keeps the error and input visible. */ }
    finally { saving.current = false; setPending(false); }
  }
  function tagLink(tag:string, shared = false) {
    const descriptionId = `${tooltipId}-${encodeURIComponent(tag)}`;
    return <Tooltip><TooltipTrigger aria-describedby={descriptionId} render={<Button type="button" variant="ghost" size="sm" className={cn('h-5 shrink text-sm font-normal whitespace-normal', shared ? 'min-w-0 px-0' : 'note-tag-chip note-tag-pill')} disabled={disabled} data-tag={encodeURIComponent(tag)} aria-label={`定位正文标签 ${tag}`} onClick={() => onLocateTag?.(tag)} onKeyDown={event => { if (shared && (event.key === 'Enter' || event.key === ' ')) event.stopPropagation(); }} />}>{tag}</TooltipTrigger><TooltipContent id={descriptionId} role="tooltip" sideOffset={6} className="animate-none">{shared ? '属性和正文均有，点击定位' : '正文标签，点击定位'}</TooltipContent></Tooltip>;
  }
  const renderOption = (tag:string,index:number) => <TagOption key={tag} tag={tag} icon={preferences.icons[tag]} vaultId={vaultId} index={index} count={candidates.length} creating={tag === create} disabled={disabled} onChangeTag={onChangeTag ? changeTag : undefined} />;
  // Keep the active settings panel mounted while its tag list refreshes.
  const optionList = virtualized
    ? <Suspense fallback={<PropertyOptionsLoading label="正在加载标签…" Skeleton={Skeleton} />}><VirtualTagOptions items={candidates} virtualizerRef={virtualizer}>{renderOption}</VirtualTagOptions></Suspense>
    : <PropertyOptionList values={candidates} label="可选属性标签" count={candidates.length}>{renderOption}</PropertyOptionList>;
  return <TooltipProvider delay={300}><div className="note-tag-editor" aria-busy={pending || loading}>
    <InlineCombobox controller={controller} multiple open autoHighlight items={candidates} filter={false} value={selected} query={query} readOnly={disabled}
      onHighlight={(_, {index,event}) => { if (virtualized && index >= 0 && !(event instanceof PointerEvent)) queueMicrotask(() => virtualizer.current?.scrollToIndex(index,{align:'auto'})); }}
      onQueryChange={(value, details) => {
        if (details.reason !== 'input-change') { details.cancel(); return; }
        setQuery(value);
        virtualizer.current?.scrollToIndex(0, {align:'start'});
      }}
      onValueChange={(next, details) => { if (disabled || saving.current || (details.event instanceof KeyboardEvent && (details.event.isComposing || details.event.repeat))) details.cancel(); else void save(next); }}>
      <ComboboxChips className="note-tag-input" role="toolbar" aria-label="已选标签">
        <div className="note-tag-header"><div className="note-tag-selected" onClick={event => { if (event.target === event.currentTarget) input.current?.focus(); }}>
          {selected.map(tag => {
            const shared = bodyTags.includes(tag) && onLocateTag;
            const sourceId = `${tooltipId}-source-${encodeURIComponent(tag)}`;
            const removeId = `${tooltipId}-remove-${encodeURIComponent(tag)}`;
            const source = bodyTags.includes(tag) ? '属性和正文均有' : '属性标签，可移除';
            return <span key={tag} className="note-tag-selected-item"><ComboboxChip value={tag} data-tag={encodeURIComponent(tag)} className="note-tag-chip note-tag-pill" aria-description={source}>{shared ? tagLink(tag, true) : <Tooltip><TooltipTrigger aria-describedby={sourceId} render={<span />}>{tag}</TooltipTrigger><TooltipContent id={sourceId} role="tooltip" className="animate-none">{source}</TooltipContent></Tooltip>}<Tooltip><TooltipTrigger aria-describedby={removeId} render={<ComboboxChipRemove className="note-tag-remove" aria-label={`移除属性标签 ${tag}`} disabled={disabled} />}><X className="size-3" /></TooltipTrigger><TooltipContent id={removeId} role="tooltip" className="animate-none">移除属性标签，保留正文标签</TooltipContent></Tooltip></ComboboxChip></span>;
          })}
          {bodyOnly.map(tag => <span key={tag} className="note-tag-selected-item">{onLocateTag ? tagLink(tag) : <Tooltip><TooltipTrigger render={<span data-tag={encodeURIComponent(tag)} className="note-tag-chip note-tag-pill" />} aria-description="正文标签，请在正文中编辑">{tag}</TooltipTrigger><TooltipContent role="tooltip" className="animate-none">正文标签，请在正文中编辑</TooltipContent></Tooltip>}</span>)}
          <ComboboxInput ref={input} autoFocus className="note-tag-search" aria-label="搜索或新建属性标签" aria-describedby={`${tooltipId}-search-hint`} onKeyDownCapture={event => {
            if (event.nativeEvent.isComposing) {
              if (event.key === 'Enter') { event.preventDefault(); event.stopPropagation(); }
              return;
            }
            if (!virtualized || (event.key !== 'Home' && event.key !== 'End') || event.shiftKey || event.ctrlKey || event.altKey || event.metaKey) return;
            event.preventDefault();
            const index = event.key === 'Home' ? 0 : candidates.length - 1;
            controller.highlight(candidates[index]);
            virtualizer.current?.scrollToIndex(index, { align: 'auto' });
          }} />
        </div></div>
      </ComboboxChips>
      <div className="note-tag-body">
      <p id={`${tooltipId}-search-hint`} className={suggestionError ? 'sr-only' : 'note-tag-hint text-xs text-secondary'}>选择或创建</p>
      {suggestionError && <PropertyOptionsFailure retry={<Button variant="ghost" className="note-property-retry" disabled={disabled} onClick={() => { input.current?.focus(); setRevision(value => value + 1); }} aria-label="重试加载标签">重试</Button>} />}
      {options ? optionList : loading && <PropertyOptionsLoading label="正在加载标签…" Skeleton={Skeleton} />}
      {!loading && !suggestionError && !candidates.length && <p className="text-xs text-secondary">{query.trim() ? normalized ? '没有匹配的标签' : '标签不能包含空格或纯数字，可用 / 分层。' : known.size ? '没有其他标签，输入名称可新建。' : '输入名称，创建第一个标签。'}</p>}
    {pending && <p role="status" className="sr-only">正在保存标签…</p>}
    {error && <p role="alert" className="text-sm text-error">{error}</p>}
      </div>
    </InlineCombobox>
  </div></TooltipProvider>;
}

  return TagPropertyEditor;
}

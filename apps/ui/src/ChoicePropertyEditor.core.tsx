import type { ComponentType, ComponentProps, SVGProps } from "react";
import { useEffect, useRef, useState } from 'react';
import type { NoteProperty, PropertyChange } from '@memocard/contracts';
import { ComboboxChip, ComboboxChipRemove, ComboboxChips, ComboboxInput, ComboboxItem } from '@ui-sdk/react/combobox';
import { useIsMobile } from "./hooks/use-mobile";
import { MobileEmptyState } from "@ui/business/MobileEmptyState";
import PropertyOptionList, { InlineCombobox } from './PropertyOptionList';
import { ChoicePill } from './ChoicePill';

type View = {
  X: ComponentType<Omit<SVGProps<SVGSVGElement>, "strokeWidth"> & { size?: number; strokeWidth?: number }>;
  PropertyOptionMenu: ComponentType<ComponentProps<typeof import("@ui/business/property-editors")["PropertyOptionMenu"]>>;
};


export function createChoicePropertyEditor(view: View) {
  const { X, PropertyOptionMenu } = view;
function normalizeOptionName(value:string) {
  const name = value.trim();
  return name.length > 0 && name.length <= 100 && ![...name].some(character => character.charCodeAt(0) < 32) ? name : null;
}

function ChoicePropertyEditor({property, busy, error, fixedOptions = false, onSave}: {fixedOptions?:boolean; property:NoteProperty; busy:boolean; error:string; onSave:(change:PropertyChange, keepOpen?:boolean)=>Promise<void>}) {
  const mobile = useIsMobile();
  const multiple = property.type === 'multiSelect';
  const [options, setOptions] = useState(property.options ?? []);
  const [selected, setSelected] = useState(Array.isArray(property.value) ? property.value : property.value ? [String(property.value)] : []);
  const propertyKey = JSON.stringify([property.value, property.options]);
  const propertyRevision = useRef({ key: propertyKey, revision: 0 });
  if (propertyRevision.current.key !== propertyKey) propertyRevision.current = { key: propertyKey, revision: propertyRevision.current.revision + 1 };
  useEffect(() => {
    const [value, options] = JSON.parse(propertyKey);
    setSelected(Array.isArray(value) ? value : value ? [String(value)] : []);
    setOptions(options ?? []);
  }, [propertyKey]);
  const [query, setQuery] = useState('');
  const [pending, setPending] = useState(false);
  const saving = useRef(false);
  const input = useRef<HTMLInputElement>(null);
  const name = query.trim();
  const valid = normalizeOptionName(name) !== null;
  const create = !fixedOptions && valid && options.length < 200 && !options.some(option => option.name === name) ? name : null;
  const candidates = options.filter(option => option.name.toLocaleLowerCase().includes(name.toLocaleLowerCase())).map(option => option.name);
  if (create) candidates.unshift(create);
  const disabled = busy || pending;
  async function save(next:string[], nextOptions = options, keepOpen = multiple, optionRename?:{from:string;to:string}) {
    if (disabled || saving.current) return false;
    saving.current = true; setPending(true);
    const revision = propertyRevision.current.revision;
    try {
      await onSave({name:property.name,type:multiple ? 'multiSelect' : 'select',value:multiple ? next : next[0] ?? '',options:nextOptions,...(JSON.stringify(nextOptions) !== JSON.stringify(options) ? {definition:true} : {}),...(optionRename ? {optionRename} : {})}, keepOpen);
      if (revision === propertyRevision.current.revision) { setSelected(next); setOptions(nextOptions); input.current?.focus(); }
      setQuery('');
      return true;
    } catch { return false; /* Preserve input and selection; the parent displays the error. */ }
    finally { saving.current = false; setPending(false); }
  }
  return <div className="note-tag-editor" data-empty={candidates.length === 0 && !name ? '' : undefined} aria-busy={pending}>
    <InlineCombobox multiple open autoHighlight items={candidates} filter={false} value={selected} query={query} readOnly={disabled}
      onQueryChange={(value,details) => { if (details.reason === 'input-change') setQuery(value); else details.cancel(); }}
      onValueChange={(next,details) => {
        if (disabled || saving.current || (details.event instanceof KeyboardEvent && (details.event.isComposing || details.event.repeat))) { details.cancel(); return; }
        const added = next.find(value => !selected.includes(value));
        if (fixedOptions && details.reason !== 'item-press') { details.cancel(); return; }
        const selection = multiple ? next : added ? [added] : fixedOptions ? selected : [];
        const nextOptions = added === create ? [...options,{name:added,color:'default' as const}] : options;
        void save(selection,nextOptions);
      }}>
      <ComboboxChips className="note-tag-input" aria-label="已选选项">
        <div className="note-tag-header"><div className="note-tag-selected" onClick={event => { if (event.target === event.currentTarget) input.current?.focus(); }}>
        {selected.map((value,index) => <ComboboxChip value={value} key={`${index}:${value}`} className={`note-tag-chip note-tag-pill note-tag-color-${options.find(option => option.name === value)?.color ?? 'default'}`}>
          <span>{value}</span>{!fixedOptions && <ComboboxChipRemove className="note-tag-remove" disabled={disabled} aria-label={`移除选项 ${value}`}><X className="size-3" /></ComboboxChipRemove>}
        </ComboboxChip>)}
        <ComboboxInput ref={input} autoFocus aria-label={fixedOptions ? "搜索选项" : "搜索或创建选项"} placeholder={selected.length ? '' : fixedOptions ? '搜索选项…' : '搜索或创建选项…'} className="note-tag-search" onKeyDownCapture={event => { if (event.key === 'Enter' && event.nativeEvent.isComposing) { event.preventDefault(); event.stopPropagation(); } }} />
        </div></div>
      </ComboboxChips>
      <div className="note-tag-body">
      <p className="note-tag-hint text-xs text-secondary">{fixedOptions ? '选择一个选项' : multiple ? '选择或创建多个选项' : '选择或创建一个选项'}</p>
      <PropertyOptionList values={candidates} label="可选选项" count={candidates.length} multiple={multiple}>
        {(value:string) => <div key={value} className="note-tag-option-row">
          <ComboboxItem value={value} disabled={disabled} className="note-tag-option" aria-label={value === create ? `创建选项 ${value}` : `选项 ${value}`}>
            {value === create && <span className="text-secondary">创建</span>}<ChoicePill name={value} options={options} />
          </ComboboxItem>
          {!fixedOptions && value !== create && <PropertyOptionMenu name={value} kind="选项" color={options.find(option => option.name === value)?.color ?? 'default'} disabled={disabled} normalizeName={normalizeOptionName}
            onChangeName={async (from,to) => {
              if (to !== null && options.some(option => option.name === to && option.name !== from)) throw new Error('同名选项已存在。');
              const nextOptions = to === null ? options.filter(option => option.name !== from) : options.map(option => option.name === from ? {...option,name:to} : option);
              const next = selected.flatMap(name => name !== from ? [name] : to === null ? [] : [to]);
              if (!await save(next,nextOptions,true,to !== null ? {from,to} : undefined)) throw new Error('无法更新选项，请重试。');
            }}
            onChangeColor={async color => {
              if (!await save(selected,options.map(option => option.name === value ? {...option,color} : option),true)) throw new Error('无法保存选项颜色，请重试。');
            }}
            deleteDescription={`将从库内所有「${property.name}」属性中删除此选项及对应已选值，其他属性和标签保留。`} /> }
        </div>}
      </PropertyOptionList>
      {mobile && !candidates.length && (fixedOptions || !name) ? <MobileEmptyState kind={name ? "loupe" : "drawer"}
        title={name ? "没有匹配项" : "还没有选项"} description={name || fixedOptions ? "试试其他关键词。" : "输入名称即可创建。"} />
        : !candidates.length && name && <p className="note-tag-hint text-xs text-secondary">{fixedOptions ? '没有匹配的选项。' : '没有匹配的选项，名称最多 100 个字。'}</p>}
    {error && <p role="alert" className="px-3 pb-2 text-sm text-error">{error}</p>}
      </div>
    </InlineCombobox>
  </div>;
}

  return { ChoicePropertyEditor, ChoicePill };
}

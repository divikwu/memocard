import { useEffect, useRef, useState, type ReactNode } from 'react';
import { combobox } from '@ui-sdk/core/combobox';
import { createParts } from '@ui-sdk/react/primitive';
import { ComboboxList } from '@ui-sdk/react/combobox';

export const InlineCombobox = createParts(combobox, { input: "input", list: "div", item: "div" }).Root;

export default function PropertyOptionList({ label, count, values, multiple = true, children }: { label:string; count:number; values:string[]; multiple?:boolean; children:(value:string,index:number)=>ReactNode }) {
  const list = useRef<HTMLDivElement>(null);
  const [canScrollDown, setCanScrollDown] = useState(false);
  useEffect(() => {
    const element = list.current;
    if (!element) return;
    const update = () => setCanScrollDown(element.scrollHeight - element.clientHeight - element.scrollTop > 1);
    update();
    element.addEventListener('scroll', update);
    const observer = new ResizeObserver(update);
    observer.observe(element);
    return () => { element.removeEventListener('scroll', update); observer.disconnect(); };
  }, [count]);
  return <div className="note-tag-options-wrap" data-overflow={canScrollDown}>
    <ComboboxList ref={list} className="note-tag-options" aria-multiselectable={multiple} aria-label={label}>{values.map(children)}</ComboboxList>
  </div>;
}

import type { ComponentType, ComponentProps, SVGProps } from "react";
import { useRef, useState } from 'react';
import { MenuItemIndicator, MenuRadioItem } from '@ui-sdk/react/menu';
import { AlertDialog, AlertDialogBackdrop, AlertDialogClose, AlertDialogContent, AlertDialogDescription, AlertDialogTitle, AlertDialogTrigger } from '@ui-sdk/react/alert-dialog';
import { tagColors, type TagColor } from './tag-colors';
import { errorMessage } from './error-messages';

type View = {
  ConfirmationBackdrop?: ComponentType<ComponentProps<typeof AlertDialogBackdrop>>;
  ConfirmationPopup?: ComponentType<Omit<ComponentProps<typeof AlertDialogContent>, "children"> & { children?: React.ReactNode }>;
  Check: ComponentType<Omit<SVGProps<SVGSVGElement>, "strokeWidth"> & { size?: number; strokeWidth?: number }>;
  Tag: ComponentType<Omit<SVGProps<SVGSVGElement>, "strokeWidth"> & { size?: number; strokeWidth?: number }>;
  MoreHorizontal: ComponentType<Omit<SVGProps<SVGSVGElement>, "strokeWidth"> & { size?: number; strokeWidth?: number }>;
  Trash2: ComponentType<Omit<SVGProps<SVGSVGElement>, "strokeWidth"> & { size?: number; strokeWidth?: number }>;
  Button: ComponentType<Omit<ComponentProps<typeof import("@ui/components/button")["Button"]>, "render">>;
  Input: ComponentType<ComponentProps<typeof import("@ui/components/input")["Input"]>>;
  DropdownMenu: ComponentType<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenu"]>>;
  DropdownMenuTrigger: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuTrigger"]>, "ref">>;
  DropdownMenuContent: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuContent"]>, "ref">>;
  DropdownMenuItem: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuItem"]>, "ref">>;
  DropdownMenuGroup: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuGroup"]>, "ref">>;
  DropdownMenuLabel: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuLabel"]>, "ref">>;
  DropdownMenuRadioGroup: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuRadioGroup"]>, "ref">>;
  DropdownMenuSeparator: ComponentType<Omit<ComponentProps<typeof import("@ui/components/dropdown-menu")["DropdownMenuSeparator"]>, "ref">>;
  TagPill: ComponentType<Omit<ComponentProps<typeof import("@ui/business/property-editors")["TagPill"]>, "variant" | "render">>;
};

export function createPropertyOptionMenu(view: View) {
  const ConfirmationPopup = view.ConfirmationPopup ?? AlertDialogContent;
  const ConfirmationBackdrop = view.ConfirmationBackdrop ?? AlertDialogBackdrop;
  const { Check, Tag, MoreHorizontal, Trash2, Button, Input, DropdownMenu, DropdownMenuTrigger, DropdownMenuContent, DropdownMenuItem, DropdownMenuGroup, DropdownMenuLabel, DropdownMenuRadioGroup, DropdownMenuSeparator, TagPill } = view;
type PropertyOptionMenuProps = {
  name:string;
  kind:'标签' | '群组' | '选项';
  color:TagColor;
  disabled:boolean;
  swatch?:boolean;
  normalizeName:(name:string)=>string | null;
  onChangeName?:(from:string,to:string | null)=>Promise<void>;
  onDelete?:()=>Promise<void>;
  onChangeColor:(color:TagColor)=>void | Promise<void>;
  deleteDescription?:string;
};

function PropertyOptionMenu({name:tag, kind, color, disabled, swatch, normalizeName, onChangeName, onDelete, onChangeColor, deleteDescription}:PropertyOptionMenuProps) {
  const [error, setError] = useState('');
  const [open, setOpen] = useState(false);
  const [name, setName] = useState(tag);
  const [removing, setRemoving] = useState(false);
  const trigger = useRef<HTMLButtonElement>(null);
  const nameInput = useRef<HTMLInputElement>(null);
  const confirmAfterClose = useRef(false);
  const [working, setWorking] = useState(false);
  const pending = useRef(false);
  const normalized = normalizeName(name);
  const managingTag = kind === '标签' && Boolean(onChangeName);
  const canDelete = Boolean(onDelete || onChangeName);
  async function change(to:string | null) {
    const save = to === null && onDelete ? onDelete : onChangeName && (() => onChangeName(tag, to));
    if (pending.current || disabled || !save) return;
    pending.current = true; setWorking(true); setError('');
    try { await save(); setOpen(false); setRemoving(false); }
    catch (cause) { setError(cause instanceof Error ? errorMessage(cause) : `无法更新${kind}，请重试。`); }
    finally { pending.current = false; setWorking(false); }
  }
  return <>
    <DropdownMenu modal={false} open={open} onOpenChangeComplete={next => {
      if (next && onChangeName) nameInput.current?.focus({ preventScroll: true });
      if (!next && confirmAfterClose.current) { confirmAfterClose.current = false; setRemoving(true); }
    }} onOpenChange={(value, details) => {
      if (working) { details.cancel(); return; }
      setOpen(value);
      if (value) { setName(tag); setError(''); }
    }}>
      <DropdownMenuTrigger render={<Button ref={trigger} type="button" variant={swatch ? "secondary" : "ghost"} size={swatch ? "icon-sm" : "icon-xs"} disabled={disabled || working} aria-label={onChangeName ? `管理${kind} ${tag}` : `设置${kind}颜色 ${tag}`} className={swatch ? "note-property-icon-trigger border-0" : "note-tag-color-trigger shrink-0"} />}>
        {swatch ? <span aria-hidden="true" className={`note-tag-color-dot note-tag-color-${color}`} /> : <MoreHorizontal className="size-4" />}
      </DropdownMenuTrigger>
      <DropdownMenuContent container={trigger.current?.closest<HTMLElement>('[role="dialog"], [role="alertdialog"]') ?? undefined} finalFocus={() => confirmAfterClose.current ? null : trigger.current} align={swatch ? "end" : "start"} side={swatch ? "bottom" : "right"} sideOffset={managingTag ? 12 : undefined}
        className={onChangeName ? 'note-property-option-menu w-56' : 'note-property-option-menu w-44'} data-tag-management={managingTag ? '' : undefined}
        aria-label={onChangeName ? `${kind}设置 ${tag}` : `${kind}颜色 ${tag}`}>
        {onChangeName ? <form className="px-2 py-1.5" onSubmit={event => { event.preventDefault(); if (normalized && normalized !== tag) void change(normalized); }}>
          <Input ref={nameInput} aria-label={`${kind}名称`} value={name} disabled={disabled || working} className="h-8 min-w-0 text-sm" onChange={event => setName(event.target.value)} onFocus={event => event.target.select()} onKeyDown={event => { if (event.key === 'Enter' && (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229)) event.preventDefault(); if (event.key !== 'Escape') event.stopPropagation(); }} />
        </form> : !swatch && <DropdownMenuGroup><DropdownMenuLabel className="truncate" data-ui-tooltip={tag} data-ui-tooltip-overflow><TagPill name={tag} /></DropdownMenuLabel></DropdownMenuGroup>}
        {canDelete && !swatch && <><DropdownMenuItem className="note-property-delete" disabled={disabled || working} onSelect={() => { setError(''); confirmAfterClose.current = true; }}><Trash2 />删除{kind}</DropdownMenuItem><DropdownMenuSeparator /></>}
        <DropdownMenuGroup><DropdownMenuLabel className="text-xs text-secondary">颜色</DropdownMenuLabel>
        <DropdownMenuRadioGroup className={kind === '标签' ? 'note-tag-color-list' : undefined} value={color} onValueChange={async value => {
          if (pending.current || disabled) return;
          pending.current = true; setWorking(true); setError('');
          try { await onChangeColor(value as TagColor); setOpen(false); }
          catch (cause) { setError(cause instanceof Error ? errorMessage(cause) : `无法保存${kind}颜色，请重试。`); }
          finally { pending.current = false; setWorking(false); }
        }}>
          {tagColors.map(([id, label]) => <MenuRadioItem key={id} value={id} disabled={disabled || working} closeOnSelect={false} className={`note-tag-color-option note-tag-color-${id}`}>
            <span aria-hidden="true" className="note-tag-color-swatch">{!swatch && <Tag className="size-3" />}</span>
            <span className="flex-1">{label}</span>
            <MenuItemIndicator className="note-tag-color-check ml-auto flex size-4 shrink-0 items-center justify-center"><Check aria-hidden="true" className="size-4" /></MenuItemIndicator>
          </MenuRadioItem>)}
        </DropdownMenuRadioGroup></DropdownMenuGroup>
        {working && <p role="status" className="px-2 py-1 text-xs text-secondary">正在更新{kind}…</p>}
        {error && <p role="alert" className="px-2 py-1 text-xs text-error">{error}</p>}
      </DropdownMenuContent>
    </DropdownMenu>
    <AlertDialog container={trigger.current?.closest<HTMLElement>('[role="dialog"], [role="alertdialog"]') ?? undefined} open={removing} onOpenChange={value => { if (!working) setRemoving(value); }}>
      {swatch && canDelete && <AlertDialogTrigger render={<Button type="button" variant="ghost" size="icon-sm" disabled={disabled || working} className="note-property-icon-trigger note-property-delete" aria-label={`删除${kind}`} />} onClick={() => setError('')}><Trash2 /></AlertDialogTrigger>}
      <ConfirmationBackdrop className="note-property-backdrop bg-overlay backdrop-blur-sm" /><ConfirmationPopup container={trigger.current?.closest<HTMLElement>('[role="dialog"], [role="alertdialog"]') ?? undefined} className="note-property-confirm surface-floating shadow-high"><AlertDialogTitle className="break-words font-semibold">删除{kind}「{tag}」？</AlertDialogTitle><AlertDialogDescription className="mt-2 text-sm text-secondary">{deleteDescription}</AlertDialogDescription>{error && <p role="alert" className="mt-2 break-words text-sm text-error">{error}</p>}<div className="note-property-confirm-actions"><AlertDialogClose render={<Button variant="outline" size="sm" disabled={disabled || working} />}>取消</AlertDialogClose><Button variant="outline" size="sm" className="text-error" disabled={disabled || working} onClick={() => void change(null)}>{working ? '正在删除…' : '确认删除'}</Button></div></ConfirmationPopup>
    </AlertDialog>
  </>;
}

  return PropertyOptionMenu;
}

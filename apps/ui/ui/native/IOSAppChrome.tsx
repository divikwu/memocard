import { Suspense, useEffect, useMemo, useRef, useState } from "react";
import type { NoteQuickFilter, VaultStatus } from "@memocard/contracts";
import type { Draft, RegisteredVault } from "../../src/bridge";
import type { NoteDeleteTarget } from "../../src/hooks/use-note-delete";
import { useIOSSurface, type NativeAction } from "../../src/ios-native";
import { useCollectionLayout } from "../../src/hooks/use-collection-layout";
import { useTagPreferences } from "../../src/hooks/use-tag-preferences";
import { recoverableLazy } from "../components/recoverable-lazy";
import { noteFontChoices, type useNoteAppearance } from "../web/note-appearance";
import "./native-chrome.css";

import { useWorkspaceAppearance } from "../web/appearance/AppearanceRuntime";
import { useWebAppearance } from "../web/WebAppearance";
import { usePreviewAppearance } from "../preview-mode";
import { getPreviewRadius } from "../preview-appearance";
import TagColorStyles from "../business/TagColorStyles";
import { readIOSPalette } from "../../src/lib/ios-palette";
import { readIOSThemeRadius } from "../../src/lib/ios-theme";

const TagEditor = recoverableLazy(() => import("../business/tag-navigation-editor").then(module => ({ default: module.TagEditor })), "标签编辑");

type View = "home" | "notes" | "tags" | "settings" | "trash";
export type IOSAppChromeProps = {
  title:string; view:View; detail:boolean; tag:string|null; quickFilter:NoteQuickFilter|null;
  tags:{name:string;count:number}[]; status:VaultStatus|null; hasVaultIssue:boolean; needsPermission:boolean;
  vaultBinding?:string; vaultStatus:string; vaults:RegisteredVault[]; canCreate:boolean; canSearch:boolean; loading:boolean;
  capabilities:ReadonlySet<string>; editing:Draft|null; pinDisabled:boolean; pinned:boolean; pinWorking:boolean;
  showRecord:boolean; busy:boolean; error:string; recoveryOpen:boolean; recoveryBusy:boolean; recoveryError:string;
  drafts:Draft[]; deleteDraftTarget:Draft|null;
  onNavigate:(view:View,tag?:string|null,filter?:NoteQuickFilter|null)=>Promise<void>;
  onBack:()=>void; onSearch:()=>void; onNew:()=>Promise<void>; onRefresh:()=>void;
  onReauthorize:()=>Promise<void>; onPin:()=>void; onDelete:(target:NoteDeleteTarget)=>void; onChoose:()=>Promise<void>; onActivate:(id:string)=>Promise<void>;
  onRenameTag:(from:string,to:string)=>Promise<void>; onRecoveryChange:(open:boolean)=>void; onRefreshDrafts:()=>Promise<void>;
  onResume:(draft:Draft)=>Promise<void>; onDismiss:(draft:Draft)=>Promise<void>; onDeleteDraft:(target:{draft:Draft;vaultId:string;vaultBinding?:string})=>void;
  onConfirmDeleteDraft:()=>Promise<void>; onCancelDeleteDraft:()=>void;
};
const draftTitle = (draft:Draft) => draft.title || draft.body.slice(0,80) || "空正文";
const draftKey = (draft:Draft) => JSON.stringify([draft.id,draft.draftKey,draft.revision,draft.recoveryScope,draft.unscoped]);

// Read resolved Web tokens once per presentation, including user-selected theme and tag colors.
function useIOSPalette() {
  const appearancePending = useWorkspaceAppearance()?.pending;
  const [tokens,setTokens]=useState<{palette?:Record<string,number[]>;radius?:number}>({});
  useEffect(()=>{
    const read=()=>setTokens({palette:readIOSPalette(),radius:readIOSThemeRadius()});
    read();
    const observer=new MutationObserver(read);
    const options={attributes:true,attributeFilter:['class','style','data-web-palette','data-web-neutral','data-ui-theme','data-ui-appearance','data-interface-theme']};
    observer.observe(document.documentElement,options);
    const theme=document.querySelector('.web-app.ui-theme');
    if(theme)observer.observe(theme,options);
    return()=>observer.disconnect();
  },[appearancePending]);
  return tokens;
}

export function IOSAppChrome(p:IOSAppChromeProps & { noteAppearance?: ReturnType<typeof useNoteAppearance> }) {
  const {palette,radius:themeRadius}=useIOSPalette();
  const { value } = useWebAppearance() ?? {};
  const { radius } = usePreviewAppearance();
  const theme = value?.theme ?? "light";
  const {vaultId,vaultName,connected}=p.status ?? {};
  const canChoose=p.capabilities.has("selectVault") && !p.busy && !p.detail;
  const canCreate=p.canCreate && !p.busy;
  const [navigationOpen,setNavigationOpen]=useState(false),[vaultOpen,setVaultOpen]=useState(false),[editingTag,setEditingTag]=useState<string|null>(null);
  const [appearanceNote, setAppearanceNote] = useState<string | null>(null);
  const vaultFromNavigation=useRef(false);
  const [layout,changeLayout]=useCollectionLayout();
  const {preferences,error:tagError,togglePinned,saveAppearance}=useTagPreferences(vaultId);
  const home:NativeAction={id:"home",title:"主页",icon:"home",selected:p.view === "home"};
  const notes:NativeAction={id:"notes",title:"所有笔记",icon:"notebook",selected:p.view === "notes"};
  const search:NativeAction={id:"search",title:"搜索全部笔记",icon:"search",disabled:!p.canSearch};
  const tags:NativeAction={id:"tags",title:"标签",icon:"hash",selected:p.view === "tags"};
  const calendar:NativeAction={id:"calendar",title:"日历",icon:"calendar",disabled:true};
  const titleMenu:NativeAction[]=[
    {id:"cards",title:"卡片",icon:"square.grid.2x2",selected:layout === "cards"},
    {id:"list",title:"列表",icon:"list.bullet",selected:layout === "list"},
    ...(p.tag && !p.quickFilter && p.view === "notes" ? [{id:"pin-tag",title:preferences.pinned.includes(p.tag) ? "取消置顶标签" : "置顶标签",icon:"pin"},{id:"edit-tag",title:"编辑名称／图标",icon:"pencil",disabled:!canCreate}] : []),
  ];
  useIOSSurface("chrome", {
    kind:"chrome",title:p.detail ? "笔记" : p.title,theme,palette,
    sections:p.detail ? undefined : [{id:"tabs",actions:[home,notes,search,tags,{id:"navigation",title:"更多",icon:"tag-grid",selected:p.view === "settings" || p.view === "trash"}]}],
    leading:{id:p.detail ? "back" : "navigation",title:p.detail ? "返回" : "导航",icon:p.detail ? "chevron.left" : "sidebar.left"},
    pin:p.editing && p.capabilities.has("setNotePinned") ? {id:"pin",title:p.pinned ? "取消固定" : "固定到主页",icon:p.pinned ? "pin.fill" : "pin",disabled:p.pinDisabled} : undefined,
    titleMenu:!p.detail && (p.view === "home" || p.view === "notes") ? titleMenu : undefined,
    menu:[
      {id:"new",title:"新建笔记",icon:"square.and.pencil",disabled:!canCreate},
      {id:"refresh",title:"刷新笔记库",icon:"arrow.clockwise",disabled:p.loading || p.busy},
      {id:"vault",title:"笔记库",icon:"folder",disabled:!canChoose},
      {id:"drafts",title:`草稿（${p.drafts.length}）`,icon:"doc.badge.clock",disabled:!connected || p.detail},
      {id:"settings",title:"设置",icon:"gearshape"},
      ...(p.noteAppearance ? [{id:"appearance",title:"外观和布局",icon:"textformat"}] : []),
      ...(p.editing?.baseHash && p.capabilities.has("deleteNote") && canCreate && !p.pinWorking ? [{id:"delete",title:"删除笔记",icon:"trash",destructive:true}] : []),
    ],
    bottom:p.showRecord ? [{...search,icon:"magnifyingglass"},{id:"capture",title:"记下此刻的想法…",icon:"plus",disabled:!canCreate}] : undefined,
  }, async action=>{
    if(action === "navigation")setNavigationOpen(true);
    if(action === "home" || action === "notes" || action === "tags")await p.onNavigate(action);
    if(action === "back")p.onBack();
    if(action === "new")await p.onNew();
    if(action === "refresh")p.onRefresh();
    if(action === "settings")await p.onNavigate("settings");
    if(action === "appearance" && p.editing && p.noteAppearance)setAppearanceNote(p.editing.id);
    if(action === "vault"){vaultFromNavigation.current=false;setVaultOpen(true);}
    if(action === "drafts")p.onRecoveryChange(true);
    if(action === "search")p.onSearch();
    if(action === "capture")window.dispatchEvent(new Event("memocard:open-native-capture"));
    if(action === "pin")p.onPin();
    if(action === "delete" && p.editing?.baseHash && vaultId)p.onDelete({id:p.editing.id,title:p.editing.title?.trim() || "新内容",vaultId:vaultId,vaultBinding:p.editing.vaultBinding ?? p.vaultBinding});
    if(action === "cards" || action === "list")changeLayout(action);
    if(action === "pin-tag" && p.tag && !await togglePinned(p.tag))setNavigationOpen(true);
    if(action === "edit-tag" && p.tag)setEditingTag(p.tag);
  });
  const pinnedTags = useMemo(() => {
    if (!navigationOpen || !preferences.pinned.length) return [];
    const tagNames = new Set(p.tags.map(tag => tag.name));
    return preferences.pinned.filter(path => tagNames.has(path)).map(path => {
      const glyph = preferences.icons[path];
      return {
        id:`tag:${path}`, path, title:path, icon:glyph?.startsWith("icon:") ? `tag-${glyph.slice(5)}` : "hash",
        emoji:glyph?.startsWith("icon:") ? undefined : glyph, selected:p.view === "notes" && p.tag === path,
      };
    });
  }, [navigationOpen, p.tags, p.tag, p.view, preferences]);
  useIOSSurface("navigation", {
    kind:"list",title:"MemoCard",presented:navigationOpen,error:tagError,resetKey:vaultId || "disconnected",
    rowRadius:themeRadius ?? Number.parseFloat(getPreviewRadius(radius).radius) * 16,
    sections:[
      {id:"pages",actions:[home,{...notes,selected:p.view === "notes" && !p.tag},calendar,tags]},
      {id:"pinned-tags",title:"置顶标签",actions:pinnedTags},
      {id:"library",message:p.hasVaultIssue ? p.vaultStatus : undefined,actions:[{id:"vault",title:vaultName || "记忆卡",icon:"tag-layers"},{id:"settings",title:"设置",icon:"tag-settings"}]},
    ],
  }, async action=>{
    setNavigationOpen(false);
    if(action === "close")return;
    if(action === "vault"){vaultFromNavigation.current=true;setVaultOpen(true);}
    else if(action.startsWith("tag:"))await p.onNavigate("notes",action.slice(4));
    else if(action === "home" || action === "notes" || action === "tags" || action === "settings")await p.onNavigate(action);
  });
  useIOSSurface("vault", {
    kind:"list",title:"笔记库",presented:vaultOpen,busy:p.busy,error:p.error,
    sections:[{id:"vaults",actions:(p.vaults.length ? p.vaults : connected && vaultId ? [{vaultId,name:vaultName || "记忆卡",active:true}] : []).map(item=>({id:`activate:${item.vaultId}`,title:item.name,icon:"square.3.layers.3d",selected:item.active,disabled:p.busy}))},
      {id:"actions",actions:[
        ...(p.capabilities.has("selectVault") ? [{id:"choose",title:"打开已有笔记库",icon:"folder",disabled:!canChoose}] : []),
        ...(p.needsPermission ? [{id:"reauthorize",title:"重新授权文件夹",icon:"checkmark.shield",disabled:p.busy}] : []),
        {id:"settings",title:"笔记库设置",icon:"gearshape"},
        {id:"trash",title:"回收站",icon:"trash",disabled:!connected || !p.capabilities.has("getTrash") || !p.capabilities.has("restoreNote")},
        {id:"help",title:"帮助",icon:"questionmark.circle",disabled:true},
      ]}],
  }, async action=>{
    if(p.busy)return;
    setVaultOpen(false);
    const returnToNavigation=vaultFromNavigation.current;
    vaultFromNavigation.current=false;
    if(action === "close" && returnToNavigation)setNavigationOpen(true);
    if(action === "choose")await p.onChoose();
    if(action === "reauthorize")await p.onReauthorize();
    if(action === "settings" || action === "trash")await p.onNavigate(action);
    if(action.startsWith("activate:")){
      const id=action.slice(9);
      if(id === vaultId)await p.onNavigate("notes");else await p.onActivate(id);
    }
  });
  useIOSSurface("drafts", {
    kind:"list",title:"草稿",presented:p.recoveryOpen,busy:p.recoveryBusy && Boolean(p.deleteDraftTarget),loading:p.recoveryBusy && !p.deleteDraftTarget,error:p.recoveryError,
    primary:{id:"refresh",title:"刷新草稿",disabled:p.recoveryBusy},
    message:p.drafts.length ? "继续编辑保留的草稿。历史草稿请先确认所属笔记库。" : "暂无草稿。",
    sections:p.drafts.map(draft=>({id:draftKey(draft),title:draftTitle(draft),
      message:[
        draft.title && draft.body.slice(0,120),
        draft.updatedAt && Number.isFinite(Date.parse(draft.updatedAt)) && new Date(draft.updatedAt).toLocaleString("zh-CN"),
        draft.unscoped && "所属笔记库待确认",
        draft.reminderDismissed && "已关闭提醒",
        draft.pendingProperties?.length && `未保存属性：${draft.pendingProperties.map(change => change.name).join("、")}`,
      ].filter(Boolean).join("\n"),
      actions:[
      {id:`resume:${draftKey(draft)}`,title:"继续编辑",icon:"pencil",disabled:p.recoveryBusy},
      ...(p.capabilities.has("deleteDraft") && draft.draftKey && draft.revision ? [{id:`delete:${draftKey(draft)}`,title:"删除草稿",icon:"trash",destructive:true,disabled:p.recoveryBusy}] : []),
      ...(p.capabilities.has("dismissDraftReminder") && draft.unscoped && draft.draftKey && draft.revision && !draft.reminderDismissed ? [{id:`dismiss:${draftKey(draft)}`,title:"不再提醒",disabled:p.recoveryBusy}] : []),
    ]})),
  }, async action=>{
    if(action === "close")p.onRecoveryChange(false);
    if(action === "refresh")await p.onRefreshDrafts();
    const draft=p.drafts.find(item=>action.endsWith(draftKey(item)));
    if(!draft)return;
    if(action.startsWith("resume:"))await p.onResume(draft);
    if(action.startsWith("dismiss:"))await p.onDismiss(draft);
    if(action.startsWith("delete:") && vaultId)p.onDeleteDraft({draft,vaultId:vaultId,vaultBinding:draft.vaultBinding ?? p.vaultBinding});
  });
  useIOSSurface("delete-draft", {
    kind:"alert",title:"删除这条草稿？",presented:Boolean(p.deleteDraftTarget) && !p.recoveryBusy,
    message:p.deleteDraftTarget ? `「${draftTitle(p.deleteDraftTarget)}」删除后无法恢复，已保存的笔记不受影响。` : undefined,
    sections:[{id:"confirm",actions:[{id:"delete",title:"确认删除",destructive:true,disabled:p.recoveryBusy}]}],
  }, async action=>{if(action === "delete")await p.onConfirmDeleteDraft();else p.onCancelDeleteDraft();});
  const tagAnchor = document.getElementById("web-main-content");
  const showTagEditor = Boolean(editingTag && tagAnchor);
  useIOSSurface("tag-editor", {kind:"web-dialog",title:"编辑标签",presented:showTagEditor}, () => setEditingTag(null));
  return <>
    <TagColorStyles />
    {editingTag && tagAnchor && <Suspense fallback={null}>
      <TagEditor key={editingTag} path={editingTag} anchor={tagAnchor} mobile icon={preferences.icons[editingTag] || ""}
        onClose={() => setEditingTag(null)} onSave={(name,icon) => saveAppearance(editingTag,name,icon,p.onRenameTag)} />
    </Suspense>}
    {appearanceNote && appearanceNote === p.editing?.id && p.noteAppearance &&
      <IOSNoteAppearance key={appearanceNote} appearance={p.noteAppearance} onClose={() => setAppearanceNote(null)} />}
  </>;
}

function IOSNoteAppearance({ appearance, onClose }: { appearance: ReturnType<typeof useNoteAppearance>; onClose: () => void }) {
  const { value, save, error } = appearance;
  const fonts = ["headingFont", "bodyFont"] as const;
  useIOSSurface("note-appearance", {
    kind:"list", title:"外观和布局", presented:true, error:error ? "无法保存此笔记的外观设置。" : undefined,
    sections:[
      ...fonts.map(key => ({id:key, title:key === "headingFont" ? "标题字体" : "正文字体",
        actions:noteFontChoices.map(font => ({id:`${key}:${font.value}`,title:font.label,selected:value[key] === font.value}))})),
      {id:"size",actions:[{id:"small",title:"小字号",selected:value.smallText}]},
    ],
  }, action => {
    if (action === "close") onClose();
    if (action === "small") save({size:value.smallText ? "16" : "14"});
    for (const key of fonts) {
      const font = noteFontChoices.find(choice => action === `${key}:${choice.value}`);
      if (font) save({[key]:font.value});
    }
  });
  return null;
}

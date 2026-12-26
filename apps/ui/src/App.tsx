import { connectSharedTagPreferences } from './shared-tag-preferences';
import { vaultReadReady } from './web-connection';
import { TagColorProvider } from './TagColorProvider';
import { renamedTag } from "./rename-tag";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { ContentType, Note, NoteFilterCounts, NotePage, NotePins, NoteQuery, NoteQuickFilter, VaultStatus } from "@memocard/contracts";
import { errorMessage, isBrowserVault, isConnectedClient, isLocalWeb, reconnectVault, request, type Draft, type DraftList, type DraftIssue, type Environment, type RegisteredVault, type SelectVaultResult } from "./bridge";
import type { EditorHandle, EditorProps } from "./editor-core";
import type { NoteDeleteProps, NoteDeleteTarget } from "./hooks/use-note-delete";
import type { QuickCaptureHandle, QuickCaptureMemory, QuickCaptureProps } from "./hooks/use-quick-capture";
import type { TrashPageProps } from "./hooks/use-trash";
import type { NoteSearchProps, NoteSearchSession } from "./use-note-search";
import type { AppSidebarProps } from "../ui/business/sidebar";
import type { NoteCollectionProps } from "../ui/business/NoteCollection";
import type { IOSAppChromeProps } from "../ui/native/IOSAppChrome";
import { preloadWebEditor, renderWebApp } from "../ui/web/WebAppView";
import { createId } from "./uuid";
import { subscribeToOpenNotes } from "./open-note";
import { useIsMobile } from "@/hooks/use-mobile";
import { isIOSNative } from "./ios-mode";
import { RecentNotes, type RecentNote } from "./recent-note";
import { recentNoteTags } from "./recent-note-tags";

type View = "home" | "notes" | "tags" | "settings" | "trash";
type TagCount = { name: string; count: number };
function pushPage(hash: string) {
  const previous = window.location.hash || '#/home';
  if (hash === previous) return;
  const history = window.history;
  const position = history.state?.memocardPosition ?? 0;
  if (history.state?.memocardPosition == null) history.replaceState({ ...history.state, memocardPosition: position }, '');
  history.pushState({ memocardPosition: position + 1, memocardPrevious: previous }, '', hash);
}
const getView = (): View => window.location.hash === "#/trash" ? "trash" : window.location.hash === "#/settings" ? "settings" : window.location.hash === "#/tags" ? "tags" : window.location.hash.startsWith("#/notes") ? "notes" : "home";
function getNoteRouteId(hash: string) {
  const encoded = /^#\/notes\/([^/]+)$/.exec(hash)?.[1];
  if (!encoded) return null;
  try { return decodeURIComponent(encoded); } catch { return null; }
}
const bridgeErrorCode = (error: unknown): string | null => typeof error === "object" && error !== null && "code" in error && typeof error.code === "string" ? error.code : null;
const bridgeErrorRetryable = (error: unknown): boolean | null => typeof error === "object" && error !== null && "retryable" in error && typeof error.retryable === "boolean" ? error.retryable : null;
// Web/H5 can replace the view while sharing the existing request, route and draft lifecycle.
export type AppViewState = {
  view: View; title: string; backLabel: string; isMobile: boolean; detailView: boolean; openingNote: boolean;
  openingNoteId?: string; openingTitle?: string; openingContentHash?: string;
  loading: boolean; working: boolean; switchingVault: boolean; refreshingPages: boolean;
  status: VaultStatus | null; environment: Environment | null; capabilities: Set<string>;
  error: unknown; notice: string; selectionNotice: string; pinReadError: unknown;
  needsPermission: boolean; unsupportedBrowser: boolean; localWebReconnectRequired: boolean;
  connectionState: boolean; detailReadFailed: boolean; canRetryDetail: boolean;
  retryableError: boolean; canRefresh: boolean; pinRetryDisabled: boolean;
  readCoverage: { rereading: boolean; onReread: () => Promise<void> };
  listTimeout: false | "initial" | "refresh" | null; canCreate: boolean;
  sidebarOpen: boolean; onSidebarOpenChange: (open: boolean) => void;
  menuOpen: boolean; onMenuOpenChange: (open: boolean) => void;
  scrollContainer: React.RefObject<HTMLElement | null>;
  sidebar: AppSidebarProps & { onRenameTag: (from: string, to: string) => Promise<void> };
  collection: NoteCollectionProps;
  editor: EditorProps | null;
  capture: QuickCaptureProps | null;
  search: NoteSearchProps;
  pinned: boolean; pinDisabled: boolean; canDeleteNote: boolean; searchMounted: boolean; onTogglePin: () => void;
  onNavigate: (view: View, tag?: string | null, filter?: NoteQuickFilter | null) => Promise<void>;
  onBack: () => void; onNew: () => Promise<void>; onSearch: () => void;
  onRefresh: () => void; onRefreshBackground: () => void; onRetryDetail: () => void;
  drafts: {
    open: boolean; onOpenChange: (open: boolean) => void; records: Draft[]; issues: DraftIssue[];
    busy: boolean; error: unknown; onRefresh: () => Promise<void>; onResume: (draft: Draft) => Promise<void>;
    onDismiss: (draft: Draft) => Promise<void>; onDelete: (draft: Draft) => void;
    deleteTarget: Draft | null; onConfirmDelete: () => Promise<void>; onCancelDelete: () => void;
    reminderCount: number; onDismissReminder: () => void;
  };
  deletion: NoteDeleteProps | null;
  onRequestDelete: (() => void) | undefined;
  trash: TrashPageProps | null;
  nativeChrome?: IOSAppChromeProps;
};

export function App({ renderView = renderWebApp, preloadEditor = preloadWebEditor }: { renderView?: (state: AppViewState) => React.ReactNode; preloadEditor?: () => Promise<unknown> } = {}) {
  const isMobile = useIsMobile() || isIOSNative;
  const [view, setView] = useState<View>(getView);
  // Full Web collection pages form complete rows at every supported grid width (1–4 columns).
  const notePageSize = !isIOSNative && (view === "home" || view === "notes") ? 36 : 30;
  const [trashVersion,setTrashVersion] = useState(0);
  const returnView = useRef<View>(getView() === "settings" || getView() === "trash" || getView() === "tags" ? "notes" : getView());
  const [homeTab, setHomeTab] = useState<"recent" | "pinned">("recent");
  const [captureOpened, setCaptureOpened] = useState(() => getView() === 'home');
  const [notePins, setNotePins] = useState<(NotePins & { vaultId: string }) | null>(null);
  const [pinReadError, setPinReadError] = useState<unknown>(null);
  const [pinWorking, setPinWorking] = useState(false);
  const pinEpoch = useRef(0);
  const [menuOpen, setMenuOpen] = useState(false);
  const [sidebarOpen, setSidebarOpen] = useState(true);
  const handleSidebarOpenChange = useCallback((open: boolean) => {
    const restoreToggleFocus = document.activeElement?.getAttribute("data-slot") === "sidebar-trigger";
    setSidebarOpen(open);
    if (restoreToggleFocus) requestAnimationFrame(() => {
      document.querySelector<HTMLButtonElement>(open ? '#desktop-sidebar [data-slot="sidebar-trigger"]' : 'main [data-slot="sidebar-trigger"]')?.focus();
    });
  }, []);
  const [searchPresentation, setSearchPresentation] = useState<"closed" | "open" | "shortcut">("closed");
  const searchOpen = searchPresentation !== "closed";
  const searchSession = useRef<NoteSearchSession | null>(null);
  const searchReturnFocus = useRef<HTMLElement | null>(null);
  const searchPageScroll = useRef(0);
  const searchNoteReturn = useRef<string | null>(null);
  const scrollContainer = useRef<HTMLElement>(null);
  const returnScroll = useRef(0);
  const refreshAnchor = useRef<{id: string; top: number} | null>(null);
  const editorHandle = useRef<EditorHandle | null>(null);
  const quickCaptureHandle = useRef<QuickCaptureHandle | null>(null);
  const quickCaptureMemory = useRef<QuickCaptureMemory | null>(null);
  const editorHash = useRef('');
  const editorPosition = useRef<number | undefined>(undefined);
  const routeHandler = useRef<() => void>(() => {});
  const routeLoading = useRef('');
  const flushingHistory = useRef(false);
  const attemptedRoute = useRef('');
  const [pendingNoteId, setPendingNoteId] = useState(() => getNoteRouteId(window.location.hash));
  const returnFocus = useRef<HTMLElement | null>(null);
  const returnNoteId = useRef<string | undefined>(undefined);
  function rememberReturnFocus(element: HTMLElement | null) {
    returnFocus.current = element;
    returnNoteId.current = element?.closest<HTMLElement>('[data-note-id]')?.dataset.noteId;
  }
  const [recoveryOpen, setRecoveryOpen] = useState(false);
  const [recoveryDismissed, setRecoveryDismissed] = useState(false);
  const [draftToDelete, setDraftToDelete] = useState<{draft:Draft; vaultId:string; vaultBinding?:string} | null>(null);
  const deletingDraft = useRef(false);
  const [noteToDelete, setNoteToDelete] = useState<NoteDeleteTarget | null>(null);
  const [reminderWorking, setReminderWorking] = useState(false);
  const [recoveryError, setRecoveryError] = useState<unknown>(null);
  const [routeReady, setRouteReady] = useState(false);
  const [status, setStatus] = useState<VaultStatus | null>(null);
  const [environment, setEnvironment] = useState<Environment | null>(null);
  const [notes, setNotes] = useState<Note[]>([]);
  const loadedVaultId = useRef<string | null>(null);
  const loadedListKey = useRef<string | null>(null);
  const [rereading, setRereading] = useState(false);
  const [listTimeout, setListTimeout] = useState<"initial" | "refresh" | null>(null);
  useLayoutEffect(() => {
    const anchor = refreshAnchor.current, container = scrollContainer.current;
    refreshAnchor.current = null;
    if (!anchor || !container) return;
    const row = Array.from(container.querySelectorAll<HTMLElement>("[data-note-id]")).find(item => item.dataset.noteId === anchor.id);
    if (row) container.scrollTop += row.getBoundingClientRect().top - anchor.top;
  }, [notes]);
  const [drafts, setDrafts] = useState<Draft[]>([]);
  const [draftIssues, setDraftIssues] = useState<DraftIssue[]>([]);
  const recoveryChoices = drafts.filter(draft => !draft.reminderDismissed && (draft.unscoped || !draft.baseHash || drafts.some(other => other !== draft && other.id === draft.id)));
  const [tags, setTags] = useState<TagCount[]>([]);
  const [indexedRecentTags, setIndexedRecentTags] = useState<{ quickFilter: string | null; tags: string[] }>();
  const recentTagFallback = useRef<{ vaultId: string; quickFilter: string | null; tags: string[] } | null>(null);
  const [folderList, setFolderList] = useState<{ vaultId: VaultStatus["vaultId"]; folders: string[] } | null>(null);
  const [registeredVaults, setRegisteredVaults] = useState<RegisteredVault[]>([]);
  const vaultListRevision = useRef(0);
  const [activeTags, setActiveTags] = useState<string[]>([]);
  const [quickFilters, setQuickFilters] = useState<NoteQuickFilter[]>([]);
  const [contentType, setContentType] = useState<ContentType | null>(null);
  const tag = activeTags.length === 1 ? activeTags[0] : null;
  const quickFilter = quickFilters.length === 1 ? quickFilters[0] : null;
  const filterScope = quickFilters.join(",") || null;
  const [filterCounts, setFilterCounts] = useState<NoteFilterCounts>();
  const [typeTags, setTypeTags] = useState<{ scope: string | null; vaultId: string | null; tags: TagCount[] }>();
  const [cursor, setCursor] = useState<string | null>(null);
  const [loading, setLoading] = useState(isConnectedClient);
  const [webConnected, setWebConnected] = useState(false);
  const [working, setWorking] = useState(false);
  const [switchingVault, setSwitchingVault] = useState(false);
  const [paging, setPaging] = useState(false);
  const [refreshingPages, setRefreshingPages] = useState(false);
  const [error, setError] = useState<unknown>("");
  const [notice, setNotice] = useState("");
  const [selectionNotice, setSelectionNotice] = useState("");
  const [editing, setEditing] = useState<(Draft & { note?: Note; recentNote?: RecentNote }) | null>(null);
  const cacheScope = status?.connected && status.vaultId && !isIOSNative
    ? JSON.stringify([status.vaultId, environment?.vaultBinding]) : null;
  const recentNotes = useMemo(() => cacheScope ? new RecentNotes() : null, [cacheScope]);
  const activeCache = useRef(recentNotes);
  useLayoutEffect(() => { activeCache.current = recentNotes; }, [recentNotes]);
  const [pendingOpenNote, setPendingOpenNote] = useState<string | null>(null);
  const generation = useRef(0);
  const refreshCount = useRef(0);
  const pendingRefresh = useRef(false);
  const loadingMore = useRef(false);
  const loadedPages = useRef(1);
  const connectionLost = useRef(false);
  const editorGeneration = useRef(0);
  const routeNoteRequest = useRef<{ id: string; generation: number; promise: Promise<Note & { vaultBinding?: string }> } | null>(null);
  const editingRef = useRef<Draft | null>(null);
  const openingLink = useRef<string | null>(null);
  const selectingVault = useRef(false);
  const leaveEditor = useCallback(async (destination?: "list" | "history") => {
    if (editingRef.current && (!editorHandle.current || !(await editorHandle.current.flush()))) return false;
    editorGeneration.current++;
    editingRef.current = null; setEditing(null);
    setPendingNoteId(destination === "history" ? getNoteRouteId(window.location.hash) : null); setWorking(false);
    editorHash.current = '';
    attemptedRoute.current = '';
    if (destination === "list") window.history.replaceState(window.history.state, '', `#/${returnView.current}`);
    return true;
  }, []);
  const [restoreRevision, setRestoreRevision] = useState(0);
  const restoreListPosition = useCallback(() => {
    if (isMobile && searchNoteReturn.current && searchNoteReturn.current === status?.vaultId) {
      searchNoteReturn.current = null;
      setSearchPresentation("open");
      return;
    }
    setRestoreRevision(revision => revision + 1);
  }, [isMobile,status?.vaultId]);
  useLayoutEffect(() => {
    if (!restoreRevision || editorHash.current) return;
    const container = scrollContainer.current;
    if (!container) return;
    container.scrollTop = returnScroll.current;
    const previous = returnFocus.current;
    const id = returnNoteId.current;
    const row = id ? Array.from(container.querySelectorAll<HTMLElement>('[data-note-id]')).find(item => item.dataset.noteId === id) : undefined;
    const target = row?.querySelector<HTMLElement>('.ui-note-open') ?? previous;
    if (target?.isConnected) target.focus({ preventScroll: true });
  }, [restoreRevision]);
  const capabilities = useMemo(() => new Set([...(status?.capabilities ?? []), ...(environment?.capabilities ?? [])]), [status, environment]);
  const sharedTagPreferencesEnabled = capabilities.has('getTagPreferences') && capabilities.has('setTagPreferences');
  useEffect(() => {
    if (status?.connected && status.vaultId && sharedTagPreferencesEnabled) return connectSharedTagPreferences(status.vaultId);
  }, [status?.connected, status?.vaultId, sharedTagPreferencesEnabled]);

  const collectionQuery = useCallback((resetFilters = false): NoteQuery => {
    const query: NoteQuery = { query: "", tags: [], limit: notePageSize };
    if (view === "notes" || view === "home") query.includeCardPreview = true;
    if (view === "home") {
      query.sort = homeTab === "pinned" ? "pinnedAt" : "updatedAt";
      if (homeTab === "pinned") query.pinned = true;
    } else if (!resetFilters) {
      if (activeTags.length) {
        query.tags = activeTags;
        query.exactTags = true;
        if (activeTags.length > 1) query.tagMatch = "any";
      }
      if (quickFilter) query.quickFilter = quickFilter;
      else if (quickFilters.length) query.quickFilters = quickFilters;
      if (view === "notes" && contentType) query.contentType = contentType;
    }
    return query;
  }, [activeTags, contentType, homeTab, notePageSize, quickFilter, quickFilters, view]);

  const refresh = useCallback(async (background = false, resetFilters = false) => {
    if (!isConnectedClient || (background && (refreshCount.current > 0 || loadingMore.current || selectingVault.current))) return;
    pendingRefresh.current = false;
    refreshCount.current++;
    setRefreshingPages(true);
    const current = ++generation.current;
    let serviceResponded = false;
    let listReadTimedOut = false;
    let listKey = "";
    if (!background) { setLoading(true); setRouteReady(false); setError(""); setListTimeout(null); }
    try {
      const environmentResult = request<Environment>("getEnvironment").then((value) => {
        if (current === generation.current) setEnvironment(value);
        return value;
      });
      const [nextStatus, nextEnvironment] = await Promise.all([request<VaultStatus>("getStatus", {background: true}), environmentResult]);
      if (current !== generation.current) return;
      setStatus(nextStatus); setEnvironment(nextEnvironment); setWebConnected(true);
      if (nextStatus.connected && !nextStatus.indexing && nextStatus.coverage.complete) {
        window.dispatchEvent(new Event(vaultReadReady));
      }
      serviceResponded = true;
      const query = collectionQuery(resetFilters);
      listKey = JSON.stringify([nextStatus.vaultId, view, query]);
      if (connectionLost.current) { connectionLost.current = false; setError(""); }
      const allowed = new Set([...nextStatus.capabilities, ...nextEnvironment.capabilities]);
      const id = getNoteRouteId(window.location.hash);
      if (nextStatus.connected && !editingRef.current && id && window.location.hash !== "#/notes/new" && allowed.has("getNote")) {
        const promise = request<Note & { vaultBinding?: string }>("getNote", { id });
        void promise.catch(() => undefined);
        routeNoteRequest.current = { id, generation: current, promise };
      }
      const revision = vaultListRevision.current;
      const vaultResult = allowed.has("listVaults") ? request<{ vaults: RegisteredVault[] }>("listVaults") : Promise.resolve({ vaults: [] });
      // Attach rejection handling now; the registry does not gate note recovery.
      const registry = vaultResult.then(value => {
        if (current === generation.current && revision === vaultListRevision.current) setRegisteredVaults(value.vaults);
      });
      void registry.catch(() => undefined);
      if (!nextStatus.connected) {
        await registry;
        if (current !== generation.current) return;
        // Keep the last list only when the same vault needs its permission renewed.
        if (!allowed.has("reauthorizeVault") || !nextStatus.vaultId || nextStatus.vaultId !== loadedVaultId.current) {
          loadedListKey.current = null;
          setNotes([]); setDrafts([]); setDraftIssues([]); setTags([]); setIndexedRecentTags(undefined); setFolderList(null); setFilterCounts(undefined); setNotePins(null);
        }
        setCursor(null); return;
      }
      let recovered: DraftList = {drafts: []};
      try { if (allowed.has("getDrafts")) recovered = await request<DraftList>("getDrafts"); }
      catch (cause) { recovered.issues = [{code:"RECOVERY_UNAVAILABLE",message:errorMessage(cause)}]; }
      if (current !== generation.current) return;
      setDrafts([...recovered.drafts,...recovered.unscopedDrafts ?? []].filter(draft => draft.baseHash || draft.title?.trim() || draft.body.trim() || draft.pendingProperties?.length));
      setDraftIssues(recovered.issues ?? []);
      setRouteReady(true);
      // Replay the loaded extent using one fresh cursor chain; never merge two snapshots.
      const pageCount = background && !resetFilters ? loadedPages.current : 1;
      const readPages = async (): Promise<NotePage | null> => {
        if (!allowed.has("queryNotes") || view === "trash" || view === "tags") return null;
        for (let attempt = 0; ; attempt++) {
          try {
            let page: NotePage | null = null;
            let nextCursor: string | null = null;
            const refreshed: Note[] = [];
            for (let index = 0; index < pageCount; index++) {
              if (current !== generation.current) return null;
              page = await request<NotePage>("queryNotes", { ...query, ...(nextCursor ? { cursor: nextCursor } : {}) });
              refreshed.push(...page.notes);
              nextCursor = page.nextCursor;
              if (!nextCursor) break;
            }
            return page && {...page, notes: refreshed};
          } catch (cause) {
            if (bridgeErrorCode(cause) === "TIMEOUT") listReadTimedOut = true;
            if (bridgeErrorCode(cause) !== "STALE_CURSOR" || attempt >= 2 || current !== generation.current) throw cause;
          }
        }
      };
      const epoch = pinEpoch.current;
      const pinsResult = allowed.has("getNotePins") ? request<NotePins>("getNotePins").then(pins => {
        if (current === generation.current && epoch === pinEpoch.current && nextStatus.vaultId) { setNotePins({ ...pins, vaultId: nextStatus.vaultId }); setPinReadError(null); }
      }).catch(cause => { if (current === generation.current && epoch === pinEpoch.current) { setNotePins(null); setPinReadError(cause); } }) : Promise.resolve();
      const includeRecent = view === "notes" && (resetFilters || !filterScope);
      const [page, tagResult] = await Promise.all([
        readPages(),
        allowed.has("listTags") ? request<{ tags: TagCount[]; recentTags?: string[] }>("listTags", { flat: true, ...(includeRecent && { includeRecent: true }) }) : null,
        allowed.has("listFolders") ? request<{ folders: string[] }>("listFolders").then(({ folders }) => {
          if (current === generation.current) setFolderList({ vaultId: nextStatus.vaultId, folders });
        }) : null,
        registry, pinsResult,
      ]);
      if (current !== generation.current) return;
      if (background && !editorHash.current && !editingRef.current && scrollContainer.current && scrollContainer.current.scrollTop > 0) {
        const container = scrollContainer.current;
        const top = container === document.scrollingElement ? 0 : container.getBoundingClientRect().top;
        const row = Array.from(container.querySelectorAll<HTMLElement>("[data-note-id]")).find(item => item.getBoundingClientRect().bottom > top);
        if (row?.dataset.noteId) refreshAnchor.current = {id: row.dataset.noteId, top: row.getBoundingClientRect().top};
      }
      loadedVaultId.current = nextStatus.vaultId ?? null;
      loadedListKey.current = page ? listKey : null;
      setListTimeout(null);
      setNotes(page?.notes ?? []); setCursor(page?.nextCursor ?? null);
      setError((previous: unknown) => bridgeErrorCode(previous) === "STALE_CURSOR" ? "" : previous);
      setFilterCounts(page?.filterCounts);
      const recentScope = resetFilters ? null : filterScope;
      // Older services omit type-scoped counts; retain their global tag list instead of reporting an empty result.
      const scopedTags = page?.quickFilterTagCounts === undefined ? (quickFilter === "untagged" ? [] : tagResult?.tags ?? []) : Object.entries(page.quickFilterTagCounts).map(([name, count]) => ({ name, count }));
      setTypeTags({ scope: recentScope, vaultId: nextStatus.vaultId, tags: scopedTags });
      const indexedTags = recentScope ? page?.recentQuickFilterTags : tagResult?.recentTags;
      setIndexedRecentTags(indexedTags && { quickFilter: recentScope, tags: indexedTags });
      setTags(tagResult?.tags ?? []);
      if (!background || resetFilters) loadedPages.current = 1;
    } catch (cause) { if (current === generation.current) {
      if (listReadTimedOut) setListTimeout(loadedListKey.current === listKey ? "refresh" : "initial");
      else setError(cause);
      if (!serviceResponded || ["BRIDGE_UNAVAILABLE", "WEB_UNAUTHORIZED"].includes(bridgeErrorCode(cause) ?? "")) { setWebConnected(false); connectionLost.current = true; }
    } }
    finally {
      refreshCount.current--;
      if (refreshCount.current === 0) setRefreshingPages(false);
      if (current === generation.current) {
        setLoading(false);
        if (pendingRefresh.current && !loadingMore.current && !selectingVault.current) void refresh(true);
      }
    }
  }, [collectionQuery, filterScope, quickFilter, view]);

  const invalidateRequests = useCallback(() => { generation.current++; }, []);
  useEffect(() => { void refresh(); return invalidateRequests; }, [refresh, invalidateRequests]);
  useEffect(() => { if (/^#\/notes\/[^/]+$/.test(window.location.hash)) void preloadEditor().catch(() => undefined); }, [preloadEditor]);
  useEffect(() => {
    const onHash = () => routeHandler.current();
    const onNativeEvent = (event: Event) => {
      const detail: unknown = (event as CustomEvent).detail;
      if (detail && typeof detail === "object" && "type" in detail && ["notesChanged", "statusChanged", "tagsChanged"].includes(String(detail.type))) {
        if (refreshCount.current > 0 || loadingMore.current || selectingVault.current) pendingRefresh.current = true;
        else void refresh(true);
      }
    };
    const onVisible = () => { if (document.visibilityState === "visible" && !selectingVault.current) void refresh(true); };
    const onFocus = () => { if (isLocalWeb || isBrowserVault) void refresh(true); };
    const poll = isLocalWeb || isBrowserVault ? setInterval(() => { if (document.visibilityState === "visible") void refresh(true); }, 5000) : undefined;
    window.addEventListener("hashchange", onHash);
    window.addEventListener("memocard:event", onNativeEvent);
    document.addEventListener("visibilitychange", onVisible);
    window.addEventListener("focus", onFocus);
    return () => { clearInterval(poll); window.removeEventListener("hashchange", onHash); window.removeEventListener("memocard:event", onNativeEvent); document.removeEventListener("visibilitychange", onVisible); window.removeEventListener("focus", onFocus); };
  }, [refresh]);
  useEffect(() => {
    if (!status?.indexing) return;
    const timer = setInterval(() => { if (document.visibilityState === "visible") void refresh(true); }, 1000);
    return () => clearInterval(timer);
  }, [status?.indexing, refresh]);
  useEffect(() => { if (!notice) return; const timer = setTimeout(() => setNotice(""), 3500); return () => clearTimeout(timer); }, [notice]);

  async function selectVault(create: boolean) {
    if (quickCaptureHandle.current?.isBusy()) return;
    if (selectingVault.current || ((editingRef.current || editorHash.current) && !(await leaveEditor("list")))) return;
    setSelectionNotice("");
    selectingVault.current = true; pinEpoch.current++;
    setSwitchingVault(true);
    generation.current++;
    editorGeneration.current++;
    setWorking(true); setLoading(false); setError("");
    try {
      const result = await request<SelectVaultResult>("selectVault", { create });
      if ("cancelled" in result) {
        if (isBrowserVault && result.diagnostic) setSelectionNotice(result.diagnostic);
        return;
      }
      if ("reconnectUrl" in result) {
        reconnectVault(result.reconnectUrl);
        return;
      }
      setActiveTags([]); setQuickFilters([]); setContentType(null); setFilterCounts(undefined); setNotePins(null); setPinReadError(null);
      setRecoveryDismissed(false); setRecoveryOpen(false);
      loadedListKey.current = null;
      setNotes([]); setDrafts([]); setDraftIssues([]); setTags([]); setIndexedRecentTags(undefined); setFolderList(null); setCursor(null);
      setPendingOpenNote(null); openingLink.current = null;
      loadedPages.current = 1;
      await refresh(false, true);
    }
    catch (cause) { setError(cause); }
    finally { selectingVault.current = false; setSwitchingVault(false); setWorking(false); }
  }

  const activateVault = useCallback(async (vaultId: string) => {
    if (quickCaptureHandle.current?.isBusy()) return;
    if (selectingVault.current || vaultId === status?.vaultId || ((editingRef.current || editorHash.current) && !(await leaveEditor("list")))) return;
    selectingVault.current = true; pinEpoch.current++;
    setSwitchingVault(true); setWorking(true); setError("");
    generation.current++; editorGeneration.current++;
    try {
      const result = await request<SelectVaultResult>("activateVault", { vaultId });
      if ("reconnectUrl" in result) { reconnectVault(result.reconnectUrl); return; }
      setActiveTags([]); setQuickFilters([]); setContentType(null); setFilterCounts(undefined); setNotePins(null); setPinReadError(null);
      loadedListKey.current = null;
      loadedPages.current = 1;
      await refresh(false, true);
    } catch (cause) { setError(cause); }
    finally { selectingVault.current = false; setSwitchingVault(false); setWorking(false); }
  }, [refresh, status?.vaultId, leaveEditor]);

  useEffect(() => {
    const onVaultShortcut = (event: KeyboardEvent) => {
      if (!event.altKey || document.querySelector("[data-vault-removal]") || event.metaKey || event.ctrlKey || event.shiftKey || event.repeat || event.isComposing || working) return;
      const match = /^Digit([1-9])$/.exec(event.code);
      if (!match) return;
      const target = event.target;
      if (target instanceof Element && target.closest("input, textarea, select, [contenteditable='true']")) return;
      const vault = registeredVaults[Number(match[1]) - 1];
      if (!vault) return;
      event.preventDefault();
      if (!vault.active) void activateVault(vault.vaultId);
    };
    window.addEventListener("keydown", onVaultShortcut);
    return () => window.removeEventListener("keydown", onVaultShortcut);
  }, [activateVault, registeredVaults, working]);

  async function reauthorizeVault() {
    setWorking(true); setError("");
    try { await request("reauthorizeVault"); await refresh(); }
    catch (cause) { setError(cause); }
    finally { setWorking(false); }
  }

  const showEditor = useCallback((draft: Draft, note?: Note, recentNote?: RecentNote) => {
    editorGeneration.current++;
    if (openingLink.current && openingLink.current !== draft.id) setPendingOpenNote(openingLink.current);
    openingLink.current = null;
    if (!editingRef.current && !editorHash.current) { returnView.current = view === 'settings' || view === 'trash' || view === 'tags' ? 'notes' : view; returnScroll.current = scrollContainer.current?.scrollTop ?? 0; rememberReturnFocus(document.activeElement as HTMLElement); }
    const hash = `#/notes/${draft.baseHash ? draft.id : 'new'}`;
    requestAnimationFrame(() => { if (editorHash.current === hash && scrollContainer.current) scrollContainer.current.scrollTop = 0; });
    editorHash.current = hash;
    if (draft.baseHash && window.location.hash === '#/notes/new' && window.history.state?.memocardDraft === draft.id) {
      window.history.replaceState(window.history.state, '', hash);
    } else pushPage(hash);
    if (!draft.baseHash) {
      window.history.replaceState({ ...window.history.state, memocardDraft: draft.id, memocardVault: status?.vaultId }, '');
    }
    editorPosition.current = window.history.state?.memocardPosition;
    setView(returnView.current);
    editingRef.current = draft;
    setEditing({ ...draft, note, recentNote });
    setPendingNoteId(null);
    setWorking(false);
  }, [view, status?.vaultId]);

  const openNote = useCallback(async (id: string, fromLink = false, draft?: Draft, unsavedPage?: Draft) => {
    if (selectingVault.current) return;
    const wasDetail = Boolean(editingRef.current || editorHash.current);
    if (editingRef.current) {
      if (editingRef.current.id === id) return;
      if (!(await leaveEditor())) { if (fromLink) setPendingOpenNote(id); return; }
    }
    if (openingLink.current && openingLink.current !== id && !fromLink) setPendingOpenNote(openingLink.current);
    openingLink.current = fromLink ? id : null;
    let currentRequest = ++editorGeneration.current;
    if (!wasDetail) { returnView.current = view === 'settings' || view === 'trash' || view === 'tags' ? 'notes' : view; returnScroll.current = scrollContainer.current?.scrollTop ?? 0; rememberReturnFocus(searchOpen ? searchReturnFocus.current : document.activeElement as HTMLElement); }
    const hash = unsavedPage ? '#/notes/new' : `#/notes/${id}`;
    editorHash.current = hash; attemptedRoute.current = hash;
    pushPage(hash);
    setPendingNoteId(id); setView(returnView.current); setMenuOpen(false);
    requestAnimationFrame(() => { if (editorHash.current === hash && scrollContainer.current) scrollContainer.current.scrollTop = 0; });
    const candidates = drafts.filter(item => item.id === id && !item.unscoped);
    const pending = draft ?? (candidates.length === 1 ? candidates[0] : undefined);
    void preloadEditor().catch(() => undefined);
    setWorking(true); setError("");
    const cached = !pending && !unsavedPage && status?.vaultId === loadedVaultId.current
      ? recentNotes?.match(notes.find(note => note.id === id)) : undefined;
    const asDraft = (note: RecentNote['note']): Draft => ({
      ...(pending ? { ...pending, updatedAt: pending.updatedAt ?? new Date().toISOString() }
        : { id: note.id, title: note.title, body: note.body, tags: note.tags, baseHash: note.contentHash }),
      relativePath: note.relativePath,
      ...(isBrowserVault ? { vaultBinding: pending?.vaultBinding ?? note.vaultBinding ?? environment?.vaultBinding } : {}),
    });
    if (cached) {
      showEditor(asDraft(cached.note), cached.note, cached);
      currentRequest = editorGeneration.current;
    }
    const isCurrent = () => currentRequest === editorGeneration.current && activeCache.current === recentNotes
      && (!cached || editingRef.current?.baseHash === cached.note.contentHash);
    try {
      const prefetched = routeNoteRequest.current;
      routeNoteRequest.current = null;
      const fresh = await (prefetched?.id === id && prefetched.generation === generation.current
        ? prefetched.promise : request<RecentNote['note']>("getNote", { id }));
      if (!isCurrent()) return;
      const entry = recentNotes?.remember(fresh);
      if (!cached) showEditor(asDraft(fresh), fresh, entry);
      else if (entry !== cached) {
        if (editorHandle.current?.canReplaceFromRead() === false) setNotice("笔记已有外部更新，已保留当前编辑");
        else {
          const draft = asDraft(fresh);
          editingRef.current = draft;
          setEditing({ ...draft, note: fresh, recentNote: entry });
        }
      }
    } catch (cause) {
      if (!isCurrent()) return;
      if (cached) {
        recentNotes?.forget(id);
        if (bridgeErrorCode(cause) === "NOTE_NOT_FOUND" && editorHandle.current?.canReplaceFromRead() !== false) {
          editingRef.current = null; setEditing(null); setPendingNoteId(id); setError(cause);
        } else setNotice("暂时无法校验笔记，已保留当前内容");
      } else if (pending) showEditor({ ...pending, updatedAt: pending.updatedAt ?? new Date().toISOString() });
      else if (unsavedPage && bridgeErrorCode(cause) === 'NOTE_NOT_FOUND') showEditor(unsavedPage);
      else setError(cause);
    } finally {
      if (currentRequest === editorGeneration.current) {
        if (!cached && activeCache.current !== recentNotes) setError(new Error("笔记库连接已变化，请重试打开笔记。"));
        setWorking(false); openingLink.current = null;
      }
    }
  }, [drafts, notes, recentNotes, status?.vaultId, showEditor, environment?.vaultBinding, leaveEditor, view, searchOpen, preloadEditor]);

  useEffect(() => () => { editorGeneration.current++; }, []);

  useEffect(() => {
    const unsubscribe = subscribeToOpenNotes(window, (id) => { setSearchPresentation("closed"); void openNote(id, true); });
    return unsubscribe;
  }, [openNote]);

  function finishEditing(saved?:Note, deleted = false) {
    const destination = `#/${returnView.current}`;
    const previous = window.history.state?.memocardPrevious;
    if (saved || deleted) {
      if (refreshCount.current || loadingMore.current) pendingRefresh.current = true;
      else void refresh(true);
    }
    if (!deleted && !pendingOpenNote && previous === destination && window.location.hash === editorHash.current) {
      window.history.back();
      return;
    }
    editorGeneration.current++;
    editingRef.current = null;
    setEditing(null);
    setPendingNoteId(null);
    editorHash.current = '';
    attemptedRoute.current = '';
    if (deleted || !previous) window.history.replaceState(window.history.state, '', destination);
    else pushPage(destination);
    setView(returnView.current);
    restoreListPosition();
    if (deleted) setPendingOpenNote(null);
    if (pendingOpenNote && !deleted) {
      const id = pendingOpenNote;
      setPendingOpenNote(null);
      void openNote(id, true);
    }
  }

  async function loadMore() {
    if (!cursor || paging || refreshCount.current > 0) return;
    loadingMore.current = true;
    setPaging(true);
    const current = generation.current;
    try {
      const page = await request<NotePage>("queryNotes", { ...collectionQuery(), cursor });
      if (generation.current !== current) return;
      setNotes((previous) => [...previous, ...page.notes.filter((note) => !previous.some((item) => item.id === note.id))]); setCursor(page.nextCursor);
      loadedPages.current++;
    } catch (cause) {
      if (generation.current === current) {
        if (bridgeErrorCode(cause) === "STALE_CURSOR") {
          loadingMore.current = false;
          await refresh(true);
        } else setError(cause);
      }
    }
    finally {
      loadingMore.current = false; setPaging(false);
      if (pendingRefresh.current && generation.current === current) void refresh(true);
    }
  }

  function changeHomeTab(tab: "recent" | "pinned") {
    if (tab === homeTab) return;
    generation.current++; loadedPages.current = 1; returnScroll.current = 0;
    loadedListKey.current = null; setListTimeout(null);
    setNotes([]); setCursor(null); setLoading(true); setError("");
    setHomeTab(tab);
    if (scrollContainer.current) scrollContainer.current.scrollTop = 0;
  }

  async function togglePinned() {
    if (!editing?.baseHash || !notePins || notePins.vaultId !== status?.vaultId || pinWorking || selectingVault.current) return;
    const id = editing.id, vaultId = notePins.vaultId, desired = !notePins.pins[id];
    const epoch = ++pinEpoch.current;
    setPinWorking(true); setPinReadError(null);
    try {
      let current: NotePins = notePins;
      for (let attempt = 0; ; attempt++) {
        try {
          const updated = await request<NotePins>("setNotePinned", { id, pinned: desired, baseHash: current.contentHash, vaultId, ...(isBrowserVault ? { vaultBinding: editing.vaultBinding ?? environment?.vaultBinding } : {}) });
          if (epoch === pinEpoch.current && loadedVaultId.current === vaultId && !selectingVault.current) {
            setNotePins({ ...updated, vaultId });
            if (isIOSNative) setNotice(desired ? "已固定到主页" : "已取消固定");
            if (refreshCount.current > 0) pendingRefresh.current = true; else void refresh(true);
          }
          break;
        } catch (cause) {
          if (bridgeErrorCode(cause) !== "HASH_CONFLICT" || attempt > 0 || epoch !== pinEpoch.current || selectingVault.current) throw cause;
          current = await request<NotePins>("getNotePins");
        }
      }
    } catch (cause) { if (epoch === pinEpoch.current) setPinReadError(cause); }
    finally { setPinWorking(false); }
  }

  const isNotePinned = Boolean(editing && notePins?.vaultId === status?.vaultId && notePins?.pins[editing.id]);
  const canWrite = Boolean(status?.connected && capabilities.has("saveNote") && (!isLocalWeb || webConnected) && (!isBrowserVault || !loading) && !switchingVault);
  const canListFolders = capabilities.has("listFolders");
  const folders = canListFolders && folderList?.vaultId === status?.vaultId ? folderList?.folders : undefined;
  const canCreate = canWrite && (!canListFolders || Boolean(folders?.length));
  const rootNotes = folders?.includes('') ?? false;
  const localWebReconnectRequired = isLocalWeb && ["BRIDGE_UNAVAILABLE", "WEB_UNAUTHORIZED"].includes(bridgeErrorCode(error) ?? "");
  const retryableError = bridgeErrorRetryable(error) ?? true;
  const chooseAllowed = capabilities.has("selectVault");
  const createAllowed = chooseAllowed && capabilities.has("createVault");
  const needsPermission = isBrowserVault && capabilities.has("reauthorizeVault");
  const unsupportedBrowser = isBrowserVault && environment !== null && !chooseAllowed;
  const vaultStatusText = isLocalWeb && !webConnected ? "等待连接本机服务" : needsPermission ? "需要重新授权" : !status?.connected ? "尚未连接"
    : status.indexing ? "正在整理笔记库"
    : status.coverage.issues > 0 ? `${status.coverage.issues} 个文件需处理`
    : status.coverage.pending > 0 ? `${status.coverage.pending} 个文件待读取`
    : !status.coverage.complete ? "部分文件待读取" : "已连接文件夹";
  const openingNote = !editing && pendingNoteId !== null && (loading || Boolean(status?.connected));
  const detailView = Boolean(editing) || openingNote;
  const showMobileRecord = !detailView && (view === "home" || view === "notes");
  const detailReadFailed = openingNote && Boolean(error) && !localWebReconnectRequired;
  const canRetryDetail = retryableError && bridgeErrorCode(error) !== "NOTE_NOT_FOUND";
  const openingNoteId = openingNote ? pendingNoteId : undefined;
  const openingSummary = openingNoteId ? notes.find(note => note.id === openingNoteId) : undefined;
  const openingTitle = openingSummary?.title?.trim();
  const visibleItems = view === "tags" ? tags : notes;
  const connectionState = !detailView && view !== "settings" && !loading && visibleItems.length === 0 && (localWebReconnectRequired || needsPermission || (Boolean(selectionNotice) && !status?.connected));
  const listTimeoutVisible = !detailView && view !== "settings" && view !== "tags" && status?.connected && !localWebReconnectRequired && !needsPermission && listTimeout;
  const title = editing ? (editing.title?.trim() || "新内容") : openingNote ? openingTitle || (error ? "笔记" : "正在打开笔记") : view === "settings" ? "设置" : view === "trash" ? "回收站" : view === "tags" ? "标签" : view === "home" ? "主页" : activeTags.length > 1 ? "筛选笔记" : tag ? `# ${tag}` : "所有笔记";
  const blankDraft = (id: string): Draft => ({
    id, title: '', body: '', tags: [], ...(tag ? { inheritedTags: [tag] } : {}), baseHash: null,
    relativePath: `${rootNotes ? '' : 'notes/'}${id}.md`, ...(isBrowserVault ? { vaultBinding: environment?.vaultBinding } : {}),
  });
  function newPageFromHistory() {
    const state = window.history.state;
    return window.location.hash === '#/notes/new' && state?.memocardVault === status?.vaultId && typeof state?.memocardDraft === 'string'
      ? blankDraft(state.memocardDraft) : undefined;
  }
  const newNote = async () => {
    if (!canCreate || selectingVault.current || ((editingRef.current || editorHash.current) && !(await leaveEditor()))) return;
    setError('');
    editorGeneration.current++;
    if (openingLink.current) setPendingOpenNote(openingLink.current);
    openingLink.current = null;
    showEditor(blankDraft(createId()));
    requestAnimationFrame(() => { if (scrollContainer.current) scrollContainer.current.scrollTop = 0; });
  };

  const resumeDraft = async (draft: Draft) => {
    if (selectingVault.current || ((editingRef.current || editorHash.current) && !(await leaveEditor()))) return;
    setRecoveryOpen(false);
    if (draft.baseHash) void openNote(draft.id, false, draft);
    else showEditor({ ...draft, ...(isBrowserVault ? { vaultBinding: draft.vaultBinding ?? environment?.vaultBinding } : {}) });
  };

  const refreshDrafts = async () => {
    if (reminderWorking || selectingVault.current) return;
    const current = generation.current;
    setReminderWorking(true);
    try {
      const recovered = await request<DraftList>("getDrafts");
      if (current !== generation.current) return;
      setDrafts([...recovered.drafts,...recovered.unscopedDrafts ?? []].filter(draft => draft.baseHash || draft.title?.trim() || draft.body.trim() || draft.pendingProperties?.length));
      setDraftIssues(recovered.issues ?? []); setRecoveryError(null);
    } catch (cause) { if (current === generation.current) setRecoveryError(cause); }
    finally { setReminderWorking(false); }
  };

  const dismissDraftReminder = async (draft: Draft) => {
    if (reminderWorking || !draft.draftKey || !draft.revision) return;
    const current = generation.current;
    setReminderWorking(true); setRecoveryError(null);
    try {
      await request("dismissDraftReminder", {id: draft.id, draftKey: draft.draftKey, revision: draft.revision, unscoped: draft.unscoped, ...(draft.recoveryScope ? {scope: draft.recoveryScope} : {})});
      if (current === generation.current) setDrafts(items => items.map(item => item.draftKey === draft.draftKey && item.revision === draft.revision && item.unscoped === draft.unscoped && item.recoveryScope === draft.recoveryScope ? {...item, reminderDismissed: true} : item));
    } catch (cause) { if (current === generation.current) setRecoveryError(cause); }
    finally { setReminderWorking(false); }
  };

  const deleteDraft = async () => {
    if (!draftToDelete || deletingDraft.current || reminderWorking || selectingVault.current) return;
    const {draft, vaultId, vaultBinding} = draftToDelete;
    const current = generation.current;
    deletingDraft.current = true; setReminderWorking(true); setRecoveryError(null);
    try {
      await request("deleteDraft", {id:draft.id, draftKey:draft.draftKey, revision:draft.revision, unscoped:draft.unscoped, ...(draft.recoveryScope ? {scope:draft.recoveryScope} : {}), vaultId, ...(vaultBinding ? {vaultBinding} : {})});
      if (current === generation.current) {
        setDrafts(items => items.filter(item => !(item.id === draft.id && item.draftKey === draft.draftKey && item.revision === draft.revision && item.unscoped === draft.unscoped && item.recoveryScope === draft.recoveryScope)));
        setNotice("草稿已删除");
      }
    } catch (cause) { if (current === generation.current) setRecoveryError(cause); }
    finally { deletingDraft.current = false; setReminderWorking(false); setDraftToDelete(null); }
  };

  const navigate = async (nextView: View, nextTag: string | string[] | null = null, nextFilter: NoteQuickFilter | NoteQuickFilter[] | null = null, nextContentType: ContentType | null = null) => {
    const nextTags = [...new Set(Array.isArray(nextTag) ? nextTag : nextTag ? [nextTag] : [])].sort();
    const nextFilters = [...new Set(Array.isArray(nextFilter) ? nextFilter : nextFilter ? [nextFilter] : [])].sort();
    const tagsChanged = JSON.stringify(nextTags) !== JSON.stringify(activeTags);
    const filtersChanged = JSON.stringify(nextFilters) !== JSON.stringify(quickFilters);
    const returningFromDetail = Boolean(editorHash.current);
    if (!(await leaveEditor())) return;
    if (nextView !== returnView.current) searchNoteReturn.current = null;
    openingLink.current = null;
    setError('');
    setView(nextView);
    if (nextView === 'home') setCaptureOpened(true);
    if (nextView !== "settings") {
      if (nextView !== view || tagsChanged || filtersChanged || nextContentType !== contentType) {
        if (view === "notes" && !activeTags.length && indexedRecentTags?.quickFilter !== filterScope && loadedListKey.current && status?.vaultId === loadedVaultId.current && status?.vaultId) {
          recentTagFallback.current = { vaultId: status.vaultId, quickFilter: filterScope, tags: recentNoteTags(notes) };
        }
        generation.current++; loadedPages.current = 1;
        loadedListKey.current = null; setListTimeout(null);
        setNotes([]); setCursor(null); setLoading(true);
      }
      if (tagsChanged) setActiveTags(nextTags);
      if (filtersChanged) setQuickFilters(nextFilters);
      setContentType(nextContentType);
    }
    pushPage(`#/${nextView}`);
    setMenuOpen(false);
    if (returningFromDetail && nextView === returnView.current) restoreListPosition();
  };

  const searchNotes = (source?: "shortcut") => {
    searchReturnFocus.current = document.activeElement as HTMLElement;
    searchPageScroll.current = scrollContainer.current?.scrollTop ?? 0;
    searchNoteReturn.current = null;
    setMenuOpen(false);
    setSearchPresentation(source === "shortcut" ? "shortcut" : "open");
  };
  const changeSearchOpen = (open: boolean) => {
    setSearchPresentation(open ? "open" : "closed");
    if (!open && isMobile) {
      searchNoteReturn.current = null;
      requestAnimationFrame(() => {
        if (scrollContainer.current) scrollContainer.current.scrollTop = searchPageScroll.current;
        const previous = searchReturnFocus.current;
        (previous?.isConnected ? previous : document.querySelector<HTMLElement>('main header button'))?.focus({preventScroll:true});
      });
    }
  };

  const searchAvailable = Boolean(status?.connected) && !switchingVault && (!isLocalWeb || webConnected) && capabilities.has("queryNotes") && capabilities.has("getNote");
  useEffect(() => {
    const onSearchKey = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k" && !event.altKey && !event.shiftKey && !event.isComposing && searchAvailable) {
        event.preventDefault();
        if (!event.repeat && !searchOpen) searchNotes("shortcut");
      }
    };
    window.addEventListener("keydown", onSearchKey);
    return () => window.removeEventListener("keydown", onSearchKey);
  }, [searchAvailable, searchOpen]);

  useEffect(() => {
    routeHandler.current = () => {
      let requested = window.location.hash || '#/home';
      if (flushingHistory.current || requested === editorHash.current || routeLoading.current === requested) return;
      if (requested === '#/notes/new' && !canCreate) return;
      routeLoading.current = requested;
      void (async () => {
        flushingHistory.current = true;
        let left: boolean;
        try { left = await leaveEditor("history"); } finally { flushingHistory.current = false; }
        // The browser can traverse more entries while an edit is being saved.
        routeLoading.current = requested = window.location.hash || '#/home';
        if (!left) {
          const position = window.history.state?.memocardPosition;
          if (position != null && editorPosition.current != null && position !== editorPosition.current) {
            window.history.go(editorPosition.current - position);
          } else if (window.location.hash !== editorHash.current) {
            window.history.replaceState(window.history.state, '', editorHash.current);
          }
          return;
        }
        attemptedRoute.current = requested;
        const noteId = getNoteRouteId(requested);
        setPendingNoteId(noteId);
        openingLink.current = null;
        if (noteId && status?.connected) {
          const draft = newPageFromHistory();
          if (draft) await openNote(draft.id, false, undefined, draft);
          else if (requested === '#/notes/new') await newNote();
          else await openNote(noteId);
        } else {
          setView(getView()); setMenuOpen(false);
          if (getView() === 'home') {
            setCaptureOpened(true);
            setActiveTags(current => current.length ? [] : current);
            setQuickFilters(current => current.length ? [] : current);
            setContentType(null);
          }
          if (requested === '#/notes' || requested === '#/home' || requested === '#/trash') restoreListPosition();
        }
      })().finally(() => { if (routeLoading.current === requested) routeLoading.current = ''; });
    };
    if (!editingRef.current && routeReady && status?.connected && attemptedRoute.current !== window.location.hash && /^#\/notes\//.test(window.location.hash)) routeHandler.current();
  });

  const captureProps: QuickCaptureProps | null = (captureOpened || isMobile) && status?.vaultId && loadedVaultId.current === status.vaultId ? {
    handle: quickCaptureHandle, memory: quickCaptureMemory, vaultId: status.vaultId, draftScope: status.draftScope,
    vaultBinding: environment?.vaultBinding, rootNotes, tags: tags.map(tag => tag.name),
    disabled: !canCreate || (isMobile && working), canImage: capabilities.has('importAttachment') || capabilities.has('pickImage'),
    docked: isMobile, active: showMobileRecord,
    draftCount: status.connected && (recoveryDismissed || recoveryChoices.length === 0) ? drafts.length : 0,
    onOpenDrafts: () => setRecoveryOpen(true),
    onContinue: isMobile && capabilities.has('saveDraft') ? draft => { showEditor(draft); rememberReturnFocus(document.querySelector<HTMLElement>('.mobile-capture-entry')); } : undefined,
    onRecorded: () => {
      setNotice('已记录'); loadedPages.current = 1;
      if ((!isMobile || view === 'home') && homeTab !== 'recent') changeHomeTab('recent');
      else if (refreshCount.current > 0 || loadingMore.current) pendingRefresh.current = true;
      else void refresh(true);
    },
  } : null;
  async function renameNavigationTag(from: string, to: string) {
    const vaultId = status?.vaultId, vaultBinding = environment?.vaultBinding;
    if (!vaultId || !vaultBinding || !canCreate || editing) throw new Error("请先完成当前编辑并连接笔记库。");
    try {
      await (await import("./rename-tag-operation")).renameTag(from, to, {vaultId,vaultBinding}, request);
      setActiveTags(current => [...new Set(current.map(tag => renamedTag(tag, from, to)))].sort());
    } finally { await refresh(); }
  }
  const sidebarProps: AppViewState["sidebar"] = {
    view, tag, quickFilter, filterCounts, tags, loadingTags: loading && tags.length === 0, onRenameTag: renameNavigationTag,
    canTrash: capabilities.has("getTrash") && capabilities.has("restoreNote"), connected: Boolean(status?.connected),
    vaultId: status?.vaultId, vaultName: status?.vaultName || "记忆卡", registeredVaults, vaultStatusText,
    hasVaultIssue: Boolean(error || needsPermission || (status?.connected && !status.indexing && !status.coverage.complete)),
    canCreate, canChooseVault: chooseAllowed, canCreateVault: createAllowed, needsPermission, working: switchingVault,
    onNavigate: navigate, onNewNote: () => { void newNote(); setMenuOpen(false); }, onSearch: searchNotes,
    onSelectVault: create => void selectVault(create), onActivateVault: vaultId => void activateVault(vaultId),
    onVaultListChange: capabilities.has("removeVaultRecord") ? vaults => {
      // Ignore list replies started before the removal completed.
      vaultListRevision.current++;
      setRegisteredVaults(vaults);
    } : undefined,
    onReauthorize: () => void reauthorizeVault(),
  };
  const changeRecoveryOpen = (open:boolean) => {if(deletingDraft.current)return;setRecoveryOpen(open);setRecoveryError(null);if(!open)setDraftToDelete(null);};
  const refreshCurrentView = () => { if(view === "trash")setTrashVersion(value=>value+1);void refresh(); };
  const editorProps: EditorProps | null = editing ? {
    initial: editing, initialNote: editing.note, recentNote: editing.recentNote, onTagsChanged: () => { void refresh(true); }, handle: editorHandle,
    capabilities, pendingLink: Boolean(pendingOpenNote), onClose: finishEditing, onSaved: finishEditing,
    onTitleChange: title => setEditing(current => current?.id === editing.id && current.title !== title ? { ...current, title } : current),
    onCommitted: note => {
      recentNotes?.remember(note);
      // Save responses omit list-only preview properties. Keep the last cover until the list refreshes.
      setNotes(current => current.map(item => item.id === note.id ? {...note, cardPreview: note.cardPreview ?? item.cardPreview} : item));
      setEditing(current => current ? { ...current, id: note.id, baseHash: note.contentHash, note } : current);
      const hash = `#/notes/${note.id}`;
      if (window.location.hash === editorHash.current && window.location.hash !== hash) {
        window.history.replaceState(window.history.state, '', hash);
      }
      editorHash.current = hash;
      // Keep the session and undo history mounted after the first commit.
      if (editingRef.current) editingRef.current = { ...editingRef.current, id: note.id, baseHash: note.contentHash };
    },
  } : null;
  const cachedRecentTags = recentTagFallback.current;
  const vaultId = status?.vaultId;
  const hasCurrentVaultList = loadedVaultId.current === vaultId;
  const recentTags = useMemo(() => {
    if (view !== "notes" || quickFilter === "untagged") return undefined;
    if (!hasCurrentVaultList) return filterScope ? undefined : [];
    const indexed = indexedRecentTags?.quickFilter === filterScope ? indexedRecentTags.tags : undefined;
    const cached = activeTags.length > 0 && cachedRecentTags?.vaultId === vaultId && cachedRecentTags?.quickFilter === filterScope ? cachedRecentTags.tags : undefined;
    const tags = indexed ?? cached ?? recentNoteTags(notes);
    return filterScope && !tags.length ? undefined : tags;
  }, [view, quickFilter, filterScope, hasCurrentVaultList, vaultId, indexedRecentTags, activeTags, cachedRecentTags, notes]);
  const backFromDetail = () => openingNote ? void navigate(returnView.current, activeTags, quickFilters, contentType) : void editorHandle.current?.finish();
  const collectionProps: NoteCollectionProps = {
    activeTag: view === "notes" ? tag : null,
    recentTags,
    filters: view === "notes" ? { tags: filterScope ? (typeTags?.scope === filterScope && typeTags.vaultId === status?.vaultId ? typeTags.tags : []) : tags, tagsLoading: loading && Boolean(filterScope) && (typeTags?.scope !== filterScope || typeTags.vaultId !== status?.vaultId), vaultId: status?.vaultId, activeTags, quickFilters, filterCounts, contentType,
      onContentTypeChange: type => void navigate("notes", activeTags, quickFilters, type),
      onChange: (nextTag, nextFilter) => void navigate("notes", nextTag, nextFilter, contentType) } : undefined,
    home: view === "home" ? { tab: homeTab, pinnedCount: notePins && notePins.vaultId === status?.vaultId ? Object.keys(notePins.pins).length : 0, onTabChange: changeHomeTab } : undefined,
    notes, loading,
    tagFiltersDisabled: switchingVault || !status?.connected || (isLocalWeb && !webConnected) || !capabilities.has("queryNotes"),
    canCreate, onNewNote: () => void newNote(), hasMore: Boolean(cursor), paging,
    loadMoreDisabled: paging || switchingVault || refreshingPages || localWebReconnectRequired || needsPermission,
    canOpen: !working && Boolean(status?.connected) && (!isLocalWeb || webConnected) && capabilities.has("getNote"),
    onOpen: id => void openNote(id), onSelectTag: name => navigate("notes", name, null, contentType), onLoadMore: () => void loadMore(), onError: setError, formatDate,
    onSelectRecentTag: name => void navigate("notes", name, quickFilters, contentType),
    onSelectAll: () => void navigate("notes", null, quickFilters, contentType),
  };
  const searchProps: NoteSearchProps = {
    open: searchOpen, preserveSession: isMobile, sessionRef: searchSession, onOpenChange: changeSearchOpen, vaultName: status?.vaultName || "笔记库",
    available: searchAvailable, returnFocus: searchReturnFocus, tags,
    onShortcutFocusBlur: searchPresentation === "shortcut"
      ? () => setSearchPresentation(current => current === "shortcut" ? "open" : current)
      : undefined,
    onOpenNote: id => { searchNoteReturn.current = isMobile ? status?.vaultId ?? null : null; setSearchPresentation("closed"); void openNote(id); },
    onOpenTag: name => { setSearchPresentation("closed"); void navigate("notes", name); },
  };
  const deletionProps: NoteDeleteProps | null = noteToDelete ? {
    target: noteToDelete,
    prepareDelete: async () => loadedVaultId.current === noteToDelete.vaultId ? editorHandle.current?.prepareDelete() ?? null : null,
    onCancel: () => setNoteToDelete(null),
    onDeleted: () => {
      const target = noteToDelete; setNoteToDelete(null);
      if (editingRef.current?.id !== target.id || loadedVaultId.current !== target.vaultId) return;
      setNotes(items => items.filter(item => item.id !== target.id));
      recentNotes?.forget(target.id);
      searchSession.current?.removeNote(target.id);
      loadedPages.current = 1; setNotice("笔记已移入回收目录");
      finishEditing(undefined, true);
    },
  } : null;
  const onRequestDelete = editing?.baseHash && status?.vaultId && capabilities.has("deleteNote") ? () => setNoteToDelete({ id: editing.id, title, vaultId: status.vaultId!, vaultBinding: editing.vaultBinding ?? environment?.vaultBinding }) : undefined;
  return <TagColorProvider vaultId={status?.vaultId} vaultBinding={environment?.vaultBinding}>{renderView({
    view, title, backLabel: isMobile && searchNoteReturn.current ? "返回搜索结果" : returnView.current === "home" ? "返回主页" : "返回笔记列表", isMobile, detailView, openingNote, loading, working, switchingVault, refreshingPages,
    openingNoteId, openingTitle, openingContentHash: openingSummary?.contentHash, status, environment, capabilities, error, notice, selectionNotice, pinReadError, needsPermission, unsupportedBrowser,
    localWebReconnectRequired, connectionState, detailReadFailed, canRetryDetail,
    retryableError, canRefresh: isConnectedClient && !loading && !working,
    pinRetryDisabled: pinWorking || refreshingPages || switchingVault,
    readCoverage: { rereading,
      onReread: async () => { setRereading(true); setError(""); try { await refresh(true); } finally { setRereading(false); } } },
    listTimeout: listTimeoutVisible || null, canCreate,
    sidebarOpen, onSidebarOpenChange: handleSidebarOpenChange, menuOpen, onMenuOpenChange: setMenuOpen, scrollContainer,
    sidebar: sidebarProps, collection: collectionProps, editor: editorProps, capture: captureProps, search: searchProps,
    pinned: isNotePinned, pinDisabled: !editing?.baseHash || !notePins || notePins.vaultId !== status?.vaultId || pinWorking || switchingVault || !status?.connected || (isLocalWeb && !webConnected),
    canDeleteNote: canWrite && !pinWorking && !working, searchMounted: Boolean(searchOpen || (isMobile && searchNoteReturn.current && searchNoteReturn.current === status?.vaultId)), onTogglePin: () => void togglePinned(),
    onNavigate: navigate, onBack: backFromDetail,
    onNew: newNote, onSearch: searchNotes, onRefresh: refreshCurrentView, onRefreshBackground: () => void refresh(true),
    onRetryDetail: () => { routeNoteRequest.current = null; if (pendingNoteId) void openNote(pendingNoteId, false, undefined, newPageFromHistory()); },
    drafts: { open: recoveryOpen, onOpenChange: changeRecoveryOpen, records: drafts, issues: draftIssues, busy: reminderWorking,
      error: recoveryError, onRefresh: refreshDrafts, onResume: resumeDraft, onDismiss: dismissDraftReminder,
      onDelete: draft => { setRecoveryError(null); if (status?.vaultId) setDraftToDelete({draft, vaultId: status.vaultId, vaultBinding: draft.vaultBinding ?? environment?.vaultBinding}); },
      deleteTarget: draftToDelete?.draft ?? null, onConfirmDelete: deleteDraft, onCancelDelete: () => { if (!deletingDraft.current) setDraftToDelete(null); },
      reminderCount: recoveryDismissed ? 0 : recoveryChoices.length, onDismissReminder: () => setRecoveryDismissed(true),
    },
    deletion: deletionProps, onRequestDelete,
    nativeChrome: isIOSNative ? {
      title, view, detail: detailView, tag, quickFilter, tags,
      hasVaultIssue: Boolean(error || needsPermission || (status?.connected && !status.indexing && !status.coverage.complete)),
      needsPermission, status, vaultBinding: environment?.vaultBinding, vaultStatus: vaultStatusText, vaults: registeredVaults,
      canCreate, canSearch: searchAvailable, loading, capabilities, editing,
      pinDisabled: !editing?.baseHash || !notePins || pinWorking || switchingVault, pinned: isNotePinned, pinWorking,
      showRecord: showMobileRecord, busy: working, error: error ? errorMessage(error) : "",
      recoveryOpen, recoveryBusy: reminderWorking, recoveryError: recoveryError ? errorMessage(recoveryError) : "",
      drafts, deleteDraftTarget: draftToDelete?.draft ?? null,
      onReauthorize: reauthorizeVault, onNavigate: navigate, onBack: backFromDetail, onSearch: searchNotes,
      onNew: newNote, onRefresh: refreshCurrentView, onPin: () => void togglePinned(), onDelete: setNoteToDelete,
      onChoose: () => selectVault(false), onActivate: activateVault, onRenameTag: renameNavigationTag,
      onRecoveryChange: changeRecoveryOpen, onRefreshDrafts: refreshDrafts, onResume: resumeDraft,
      onDismiss: dismissDraftReminder, onDeleteDraft: setDraftToDelete, onConfirmDeleteDraft: deleteDraft,
      onCancelDeleteDraft: () => { if (!deletingDraft.current) setDraftToDelete(null); },
    } : undefined,
    trash: status?.connected && capabilities.has("getTrash") && capabilities.has("restoreNote") ? {
      vaultId: status.vaultId ?? "", vaultBinding: environment?.vaultBinding, refreshVersion: trashVersion,
      canPermanentlyDelete: capabilities.has("permanentlyDeleteNote"), onRestored: () => { if (refreshCount.current > 0) pendingRefresh.current = true; else void refresh(true); },
    } : null,
  })}</TagColorProvider>;
}

function formatDate(value: string) {
  const date = new Date(value);
  return Number.isNaN(date.valueOf()) ? "时间未知" : new Intl.DateTimeFormat("zh-CN", { month: "long", day: "numeric", hour: "2-digit", minute: "2-digit" }).format(date);
}

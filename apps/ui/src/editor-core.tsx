import { pickImages } from "./pick-images";
import { contentTypePropertyKey } from '@memocard/contracts';
import { Suspense, useCallback, useEffect, useLayoutEffect, useRef, useState, type ComponentType, type ComponentProps } from 'react';
import { request, errorMessage, type Draft } from './bridge';
import type { Note, NoteProperties as Properties, PropertyChange, PropertyUpdateResult } from '@memocard/contracts';
import type { RecentNote } from "./recent-note";
import { EditorSession } from './editor-session';
import { isBrowserVault } from './client-mode';
import { localWebReconnected } from './web-connection';
import { createId } from './uuid';
import { useTagColorVault, useTagVaultBinding } from './TagColorProvider';
import { changeTagSettings } from './tag-settings';
import type { Editor as TiptapEditor } from '@tiptap/react';
import { changeNoteProperty, changeNoteTitle, endNoteTyping, resetNoteHistory, type NoteEdit } from './rich-note-history';
import { useIsMobile } from './hooks/use-mobile';
import { recoverableLazy } from '@ui/components/recoverable-lazy';

const ReloadConflictDialog = recoverableLazy(() => import('@ui/business/ReloadConflictDialog'), '重新加载确认框');
const DraftFolderDialog = recoverableLazy(() => import('@ui/business/DraftFolderDialog'), '目录选择器');

export type EditorHandle = { canReplaceFromRead: () => boolean; flush: () => Promise<boolean>; finish: () => Promise<void>; prepareDelete: () => Promise<{id:string; contentHash:string} | null> };
export type EditorProps = {
  initial: Draft; initialNote?: Note; recentNote?: RecentNote; capabilities: Set<string>; pendingLink?: boolean;
  waitForPropertyLayout?: boolean;
  onClose: () => void; onSaved: (note: Note) => void;
  onTagsChanged?: (from:string, to:string | null) => void;
  onCommitted?: (note: Note) => void; onTitleChange?: (title: string | undefined) => void; handle?: React.RefObject<EditorHandle | null>;
};
export type EditorUI = {
  Button: ComponentType<Omit<ComponentProps<typeof import('@ui/components/button').Button>, 'render'>>;
  PageNotice: ComponentType<ComponentProps<typeof import('../ui/business/PageNotice').PageNotice>>;
  NoteProperties: ComponentType<ComponentProps<typeof import('../ui/business/NoteProperties').default>>;
  RichMarkdownEditor: typeof import('../ui/business/RichMarkdownEditor').RichMarkdownEditor;
  className?: string;
  contentClassName?: string;
};

// Create each view once at its entry point; the save session and history stay shared.
export function createEditor({ Button, PageNotice, NoteProperties, RichMarkdownEditor, className = 'note-editor', contentClassName = 'typeset-content' }: EditorUI) {
return function Editor({ initial, initialNote, recentNote, capabilities, pendingLink = false, waitForPropertyLayout = false, onClose, onSaved, onCommitted, onTitleChange, onTagsChanged, handle }: EditorProps) {
  const isMobile = useIsMobile();
  const vaultId = useTagColorVault();
  const vaultBinding = useTagVaultBinding();
  const page = useRef<HTMLElement>(null);
  const field = useRef<HTMLDivElement>(null);
  const titleField = useRef<HTMLTextAreaElement>(null);
  const richEditor = useRef<TiptapEditor | null>(null);
  const propertyWrite = useRef<Promise<void>>(Promise.resolve());
  const propertyValues = useRef<Record<string, PropertyChange>>({});
  const libraryEdit = useRef(false);
  const recordingSavedValue = useRef(false);
  const lastEnteredTitle = useRef<string | null>(null);
  const initialDraft = useRef(initial).current;
  const autoFocus = useRef(!isMobile || !initialDraft.baseHash).current;
  const reserveBodySpace = Boolean(initialDraft.baseHash && capabilities.has('getNoteProperties'));
  const stableBodyPosition = waitForPropertyLayout && reserveBodySpace;
  const titleFirst = initialDraft.title !== undefined && !initialDraft.baseHash;
  const [, render] = useState(0);
  const [working, setWorking] = useState(false);
  const [propertyData, setPropertyData] = useState<Properties>();
  const restoreImageFocus = useRef(false);
  const [localError, setLocalError] = useState('');
  const [confirmReload, setConfirmReload] = useState(false);
  const [folderPickerOpen, setFolderPickerOpen] = useState(false);
  const lastNote = useRef<Note | null>(null);
  const callbacks = useRef({ onCommitted, onTitleChange });
  callbacks.current = { onCommitted, onTitleChange };
  const [session] = useState(() => new EditorSession(initialDraft, request, capabilities.has('saveDraft'), () => render(value => value + 1), note => { lastNote.current = note; setPropertyData((note as PropertyUpdateResult).propertyData); callbacks.current.onCommitted?.(note); }, !isBrowserVault));
  const { body, relativePath, title, tags } = session.current;
  // Default filenames remain in the save session without filling the title input.
  const titleValue = !lastEnteredTitle.current?.trim() && /^(?:新内容|未命名)(?: \([1-9]\d*\))?$/.test(title ?? '') ? '' : title ?? '';
  const note = lastNote.current ?? initialNote;
  const metadata = note?.id === session.current.id ? note : undefined;
  useLayoutEffect(() => {
    const element = titleField.current;
    if (!element) return;
    const resize = () => { element.style.height = 'auto'; element.style.height = `${element.scrollHeight}px`; };
    resize();
    let frame = 0;
    // Updating the observed element inside the callback can cause a resize loop.
    const observer = new ResizeObserver(() => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(resize);
    });
    observer.observe(element);
    return () => { observer.disconnect(); cancelAnimationFrame(frame); };
  }, [title]);
  useEffect(() => { callbacks.current.onTitleChange?.(title); }, [title]);
  const canSave = capabilities.has('saveNote');
  const busy = useRef(false);
  const interacted = useRef(false);
  useEffect(() => {
    if (!working && restoreImageFocus.current) {
      restoreImageFocus.current = false;
      field.current?.focus();
    }
  }, [working]);
  const update = (nextBody: string, path?: string) => { if (canSave) session.update(nextBody, path); };
  async function flush(folder?: string) {
    if (busy.current) return false;
    if (!canSave) return !session.dirty;
    busy.current = true; setWorking(true); setLocalError('');
    try { await session.flush(folder); return true; }
    catch { return false; }
    finally { busy.current = false; setWorking(false); }
  }
  useLayoutEffect(() => {
    if (handle) handle.current = { canReplaceFromRead: () => !interacted.current && !busy.current && !session.dirty && !lastNote.current, flush, finish, prepareDelete:async()=>{
      if (!(await flush()) || !session.current.baseHash) return null;
      return {id:session.current.id,contentHash:session.current.baseHash};
    } };
    return () => { if (handle) handle.current = null; };
  });
  useEffect(() => {
    session.activate();
    if (autoFocus) { if (titleFirst) titleField.current?.focus(); else if (!stableBodyPosition) field.current?.focus(); }
    else page.current?.focus({preventScroll:true});
    if (!initialDraft.baseHash && initialDraft.title !== undefined && canSave) void session.save().catch(() => undefined);
    if (initialDraft.updatedAt && canSave) session.update(session.current.body);
    const unload = (event: BeforeUnloadEvent) => { if (session.dirty) { event.preventDefault(); event.returnValue = ''; } };
    const hidden = () => { if (document.visibilityState === 'hidden') void session.recover().catch(() => undefined); };
    const reconnected = () => { if (session.dirty) void session.save().catch(() => undefined); };
    window.addEventListener('beforeunload', unload); document.addEventListener('visibilitychange', hidden);
    window.addEventListener(localWebReconnected, reconnected);
    return () => {
      session.dispose();
      window.removeEventListener('beforeunload', unload);
      document.removeEventListener('visibilitychange', hidden);
      window.removeEventListener(localWebReconnected, reconnected);
    };
  }, [session, initialDraft, canSave, titleFirst, autoFocus, stableBodyPosition]);
  function applyNoteEdit(next: NoteEdit, previous: NoteEdit) {
    if (recordingSavedValue.current) return;
    if (next.title !== previous.title) {
      lastEnteredTitle.current = next.title ?? '';
      session.update(session.current.body, session.current.relativePath, next.title ?? '');
    }
    for (const [name, change] of Object.entries(next.properties)) {
      if (JSON.stringify(change) !== JSON.stringify(previous.properties[name])) {
        const current = propertyValues.current[name];
        if (current && current.type === change.type && JSON.stringify(current.value) === JSON.stringify(change.value)) continue;
        propertyValues.current[name] = change;
        propertyWrite.current = session.changeProperty(change);
        void propertyWrite.current.catch(() => undefined);
      }
    }
  }
  async function setCreatedAt(value:string) {
    if (busy.current) throw new Error('请等待当前修改保存。');
    busy.current = true; setWorking(true);
    try { await session.setCreatedAt(value); }
    finally { busy.current = false; setWorking(false); }
  }
  async function applyProperty(change: PropertyChange, previous?: PropertyChange) {
    if (busy.current || !capabilities.has('updateNoteProperty')) throw new Error('暂时无法编辑属性。');
    const contentType = change.name === contentTypePropertyKey;
    if (contentType) {
      const override = metadata?.contentTypeOverride;
      previous = override ? {name:change.name,type:'text',value:override} : {name:change.name,remove:true};
    }
    if (previous && richEditor.current && !change.definition && !change.create && (!change.remove || contentType) && !change.renameTo) {
      const value = change.remove ? change : { name: change.name, type: change.type, value: change.value, ...(change.definitionHash ? { definitionHash: change.definitionHash } : {}) };
      propertyValues.current[change.name] = previous;
      if (changeNoteProperty(richEditor.current, value, previous)) await propertyWrite.current;
      return;
    }
    libraryEdit.current = true;
    try {
      await session.changeProperty(change);
      const editor = richEditor.current;
      if (editor) {
        resetNoteHistory(editor, session.current.title);
        propertyValues.current = {};
        // Creating a choice also selects it. Keep that note-local selection undoable
        // after the new library option is committed, without deleting the option.
        const before = previous && (Array.isArray(previous.value) ? previous.value : previous.value ? [previous.value] : []);
        if (previous && change.definition && change.type === previous.type && !change.optionRename && change.options && before?.every(value => change.options!.some(option => option.name === value))) {
          propertyValues.current[change.name] = {name:change.name,type:change.type,value:change.value};
          recordingSavedValue.current = true;
          try { changeNoteProperty(editor, {name:change.name,type:change.type,value:change.value,definitionHash:change.definitionHash}, previous); }
          finally { recordingSavedValue.current = false; }
        }
      }
    } finally { libraryEdit.current = false; }
  }
  async function changeTag(from:string, to:string | null) {
    const binding = session.current.vaultBinding ?? vaultBinding;
    if (busy.current || !vaultId || !binding || !canSave || !capabilities.has('updateNoteProperty')) throw new Error('暂时无法编辑标签。');
    const vault = {vaultId, vaultBinding:binding};
    busy.current = true; setWorking(true);
    let flushed = false;
    try {
      const operations = await import('./rename-tag-operation');
      const changeNotes = async () => {
        await session.flush();
        flushed = true;
        if (to === null) await operations.deleteTag(from, vault, request);
        else await operations.renameTag(from, to, vault, request);
      };
      if (to === null) {
        await changeNotes();
        try { await changeTagSettings(vault, from, to); }
        catch { throw new Error('标签内容已更新，但外观设置未能保存，请重试。'); }
      } else {
        await operations.renameTagWithAppearance(vault, from, to, changeNotes, () => changeTagSettings(vault, from, to));
      }
    } finally {
      try {
        // Refresh even after a partial operation, so a later edit uses the current hash.
        if (flushed) {
          const saved = await request<Note>('getNote', {...vault, id:session.current.id});
          lastNote.current = saved;
          session.replace({...session.current, body:saved.body, title:saved.title, tags:saved.tags, relativePath:saved.relativePath, baseHash:saved.contentHash});
          if (richEditor.current) resetNoteHistory(richEditor.current, saved.title);
          callbacks.current.onCommitted?.(saved);
          onTagsChanged?.(from, to);
        }
      } finally { busy.current = false; setWorking(false); }
    }
  }
  async function finish() { if (await flush()) { if (lastNote.current) onSaved(lastNote.current); else onClose(); } }
  async function image(insert: (markdown: string) => void) {
    if (busy.current) return;
    busy.current = true; setWorking(true);
    try {
      const current = session.current;
      const { attachments, errors } = await pickImages({ noteId: current.id, notePath: current.relativePath, ...(current.vaultBinding ? { vaultBinding: current.vaultBinding } : {}) });
      if (attachments.length) {
        insert(attachments.map(image => `![图片](${image.markdownPath})`).join('\n\n'));
        update(session.current.body, attachments[0].notePath ?? current.relativePath);
      }
      setLocalError(errors.join('\n'));
    } catch (error) { setLocalError(errorMessage(error)); }
    finally { busy.current = false; restoreImageFocus.current = true; setWorking(false); }
  }
  async function reload() {
    setConfirmReload(false);
    setWorking(true);
    try {
      await session.recover();
      const note = await request<Note>('getNote', { id: session.current.id });
      // Commit the chosen source version with its hash so the bridge clears matching recovery.
      session.replace({ ...session.current, body: note.body, title: note.title, tags: note.tags, relativePath: note.relativePath, baseHash: note.contentHash, pendingProperties: [] }, true);
      if (richEditor.current) resetNoteHistory(richEditor.current, note.title);
      await session.flush();
      setLocalError('');
    } catch (error) { setLocalError(errorMessage(error)); }
    finally { setWorking(false); }
  }
  async function copy() {
    setWorking(true);
    try {
      await session.recover();
      const id = createId();
      const current = session.current;
      const directory = current.relativePath?.slice(0, current.relativePath.lastIndexOf('/') + 1) ?? 'notes/';
      session.replace({ id, title: current.title, body: current.body, tags: current.tags, pendingProperties: current.pendingProperties, baseHash: null, relativePath: `${directory}${id}.md`, ...(current.vaultBinding ? { vaultBinding: current.vaultBinding } : {}) });
      if (richEditor.current) resetNoteHistory(richEditor.current, current.title);
      await session.flush();
      // Retire the original recovery only after the copy is durably committed.
      if (capabilities.has('saveDraft')) await request('saveDraft', { ...current, title: undefined, body: '', tags: [], baseHash: null, pendingProperties: [] });
    } catch (error) { setLocalError(errorMessage(error)); }
    finally { setWorking(false); }
  }
  const error = localError || (session.error ? errorMessage(session.error) : '');
  const propertyRejected = session.propertyRejected;
  const canChooseFolder = session.missingSaveFolder && capabilities.has('listFolders');
  const heading = <textarea ref={titleField} rows={1} aria-label="页面标题" placeholder="新内容" className="note-page-title" value={titleValue} readOnly={working || !canSave} onChange={event => {
      const value = event.target.value.replace(/[\r\n]+/g, ' ');
      lastEnteredTitle.current = value;
      if (richEditor.current) changeNoteTitle(richEditor.current, value); else session.update(session.current.body, undefined, value);
    }} onBlur={() => { if (richEditor.current) endNoteTyping(richEditor.current); }} onKeyDown={event => {
      if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return;
      if (event.key === 'Enter') { event.preventDefault(); if (event.metaKey || event.ctrlKey) void finish(); else field.current?.focus(); }
    }} />;
  const undoKey = useCallback((event: KeyboardEvent | React.KeyboardEvent) => {
    const native = 'nativeEvent' in event ? event.nativeEvent : event;
    if (!(event.metaKey || event.ctrlKey) || event.altKey || native.isComposing || native.keyCode === 229) return;
    const undo = event.key.toLowerCase() === 'z', redo = event.key.toLowerCase() === 'y' && event.ctrlKey;
    const editor = richEditor.current;
    if ((!undo && !redo) || !editor || editor.view.composing) return;
    if (!canSave || working || libraryEdit.current) { event.preventDefault(); event.stopPropagation(); return; }
    const input = event.target;
    // Unsubmitted field text and search queries retain their local input undo.
    if ((input instanceof HTMLInputElement || input instanceof HTMLTextAreaElement) && input !== titleField.current && (input.value || input.closest('form'))) return;
    event.preventDefault(); event.stopPropagation();
    if (redo || event.shiftKey) editor.commands.redo(); else editor.commands.undo();
  }, [canSave, working]);
  useEffect(() => {
    // Closing an in-place property form can leave focus on the page itself.
    const key = (event: KeyboardEvent) => { if (event.target === document.body || event.target === document.documentElement) undoKey(event); };
    window.addEventListener('keydown', key);
    return () => window.removeEventListener('keydown', key);
  }, [undoKey]);
  const saveStatus = session.state === 'conflict' ? '存在冲突，尚未保存' : propertyRejected ? '属性未更改' : canChooseFolder ? error : '保存失败，请重试';
  const showSaveStatus = isMobile && canSave && (session.state === 'error' || session.state === 'conflict');
  return <section ref={page} tabIndex={!autoFocus ? -1 : undefined} aria-label={initial.baseHash ? '编辑笔记' : '新建笔记'} className={className} onPointerDownCapture={() => { interacted.current = true; }} onInputCapture={() => { interacted.current = true; }} onKeyDownCapture={event => { interacted.current = true; undoKey(event); }}>
    <NoteProperties recentNote={recentNote} scopeKey={initialDraft.id} reserveBodySpace={reserveBodySpace} waitForPropertyLayout={waitForPropertyLayout} saveError={error} renderHeader={(notice, ownsSaveError) => <>
      {error && (!ownsSaveError || canChooseFolder) && <PageNotice title={session.state === 'conflict' ? '笔记存在冲突' : propertyRejected ? '属性未更改' : session.state === 'error' ? '保存未完成' : '操作未完成'} actions={(session.state === 'error' && !propertyRejected || session.state === 'conflict') ? <>
        {canChooseFolder ? <Button variant="outline" size="sm" disabled={working || !canSave} onClick={() => setFolderPickerOpen(true)}>重新选择目录</Button> :
          session.state === 'error' && !propertyRejected && <Button variant="outline" size="sm" disabled={working || !canSave} onClick={() => { if (session.current.pendingProperties?.length) void flush(); else void finish(); }}>重试保存</Button>}
        {session.state === 'conflict' && <><Button variant="outline" size="sm" disabled={working} onClick={() => void copy()}>另存副本</Button><Button variant="outline" size="sm" disabled={working} onClick={() => setConfirmReload(true)}>重新加载</Button><Button variant="outline" size="sm" onClick={() => field.current?.focus()}>继续编辑</Button></>}
      </> : undefined}>{error}</PageNotice>}
      {notice}
      {pendingLink && <PageNotice tone="info" title="有待打开的笔记">完成当前记录后，将打开收到的笔记链接。</PageNotice>}
      {heading}
      {showSaveStatus && <div className="mobile-save-status" role="status" aria-live="polite" aria-atomic="true">{saveStatus}</div>}
    </>} pendingChanges={session.current.pendingProperties} savedProperties={propertyData} vaultBinding={session.current.vaultBinding} iconAccess={capabilities.has('getPropertyIcons') && capabilities.has('setPropertyIcon')} layoutConnection={vaultId ? {vaultId,read:capabilities.has('getPropertyLayout'),write:capabilities.has('setPropertyLayout')} : undefined} onChangeTag={changeTag} note={metadata} tags={tags} inheritedTags={session.current.inheritedTags} relativePath={relativePath} canRead={capabilities.has('getNoteProperties')} canEdit={canSave && capabilities.has('updateNoteProperty')} busy={working} onApply={applyProperty} onApplyValue={applyProperty} onSetCreatedAt={canSave && capabilities.has('setNoteCreatedAt') ? setCreatedAt : undefined} onLocateTag={tag => {
      const target = Array.from(field.current?.querySelectorAll('.rich-inline-tag') ?? []).find(element => element.getAttribute('data-tag') === encodeURIComponent(tag));
      if (!target) return;
      field.current?.focus();
      const range = document.createRange(); range.selectNodeContents(target);
      const selection = window.getSelection(); selection?.removeAllRanges(); selection?.addRange(range);
      target.scrollIntoView({block:'center'});
    }}>
      <div className={contentClassName}><RichMarkdownEditor autoFocus={autoFocus && !titleFirst && (stableBodyPosition ? 'if-visible' : true)} ref={field} value={body} title={title} onEditorReady={editor => { richEditor.current = editor; }} onNoteEdit={applyNoteEdit} notePath={relativePath!} disabled={working || !canSave} onChange={value => update(value)} onSave={() => void finish()} onError={setLocalError} onImage={capabilities.has('pickImage') ? insert => void image(insert) : undefined} /></div>
    </NoteProperties>
    {confirmReload && <Suspense fallback={null}><ReloadConflictDialog onCancel={() => setConfirmReload(false)} onConfirm={() => void reload()} /></Suspense>}
    {folderPickerOpen && <Suspense fallback={null}><DraftFolderDialog onClose={() => setFolderPickerOpen(false)} onSave={folder => { setFolderPickerOpen(false); void flush(folder); }} /></Suspense>}
  </section>;
}
}

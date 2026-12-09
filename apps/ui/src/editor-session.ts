import { inlineTags } from './inline-tags';
import type { Note, PropertyChange, PropertyUpdateResult } from '@memocard/contracts';
import type { Draft } from './bridge';
import { createId } from './uuid';

type Transport = <T>(operation: string, params?: Record<string, unknown>) => Promise<T>;
export type SaveState = 'idle' | 'saving' | 'saved' | 'error' | 'conflict' | 'indexing';
const key = (draft: Draft) => JSON.stringify([draft.title, draft.body, draft.tags, draft.inheritedTags, draft.relativePath]);
export const conflictError = (error: unknown) => Boolean(error && typeof error === 'object' && 'code' in error && ['REVISION_CONFLICT', 'HASH_CONFLICT', 'SOURCE_CONFLICT', 'NOTE_NOT_FOUND', 'NOTE_DELETED'].includes(String(error.code)));
const isPropertyRejection = (error: unknown) => Boolean(error && typeof error === 'object' && 'code' in error && (error.code === 'INVALID_PROPERTY' || error.code === 'LOSSY_PROPERTY_CONVERSION'));

/** One queue owns both recovery and source writes, so an old commit cannot erase newer recovery. */
export class EditorSession {
  current: Draft;
  state: SaveState = 'idle';
  error: unknown = null;
  propertyRejected = false;
  private persisted: string;
  private tail: Promise<unknown> = Promise.resolve();
  private recoveryQueued?: Promise<unknown>;
  private hadRecovery = false;
  private timer?: ReturnType<typeof setTimeout>;
  private disposed = false;
  private writing = false;
  private propertyRecovery = false;
  private definitionHash?: string;
  private draftSession = createId();
  constructor(initial: Draft, private transport: Transport, private canDraft: boolean, private notify: () => void, private committed: (note: Note) => void, private isolateDrafts = false) {
    const inheritedTags = !initial.baseHash ? initial.inheritedTags ?? (!initial.body.trim() ? initial.tags : []) : [];
    this.current = { ...initial, ...(inheritedTags.length ? { inheritedTags } : {}), tags: inlineTags(initial.body), relativePath: initial.relativePath ?? `notes/${initial.id}.md` };
    if (isolateDrafts) this.current = {...this.current,draftKey:`${this.draftSession}:${initial.id}`,recoveredFrom:initial.updatedAt && initial.revision ? {draftKey:initial.draftKey ?? initial.id,revision:initial.revision,...(initial.unscoped ? {unscoped:true,...(initial.recoveryScope ? {scope:initial.recoveryScope} : {})} : {})} : initial.recoveredFrom};
    this.hadRecovery = Boolean(initial.updatedAt);
    this.propertyRecovery = Boolean(initial.pendingProperties?.length);
    this.persisted = initial.baseHash && !initial.updatedAt ? key(this.current) : '';
  }
  private hasPropertyInput(draft = this.current) {
    return draft.pendingProperties?.some(change => !change.remove && (change.create || typeof change.value === 'boolean' || (Array.isArray(change.value) ? change.value.length > 0 : Boolean(change.value?.trim()))));
  }
  private get bodyDirty() { return key(this.current) !== this.persisted && Boolean(this.current.baseHash || this.current.title?.trim() || this.current.body.trim() || this.hasPropertyInput()); }
  get dirty() { return this.bodyDirty || Boolean(this.current.baseHash && this.current.pendingProperties?.length); }
  get missingSaveFolder() {
    return !this.current.baseHash && (this.error as { code?: string } | null)?.code === 'FOLDER_NOT_FOUND';
  }
  private emit() { if (!this.disposed) this.notify(); }
  private failed(error: unknown, propertyRejected = false) {
    const indexing = Boolean(error && typeof error === 'object' && 'code' in error && error.code === 'INDEXING');
    this.error = indexing ? null : error;
    this.propertyRejected = propertyRejected;
    this.state = indexing ? 'indexing' : conflictError(error) ? 'conflict' : 'error';
    if (indexing && !this.disposed) {
      clearTimeout(this.timer);
      this.timer = setTimeout(() => { void this.save().catch(() => undefined); }, 1000);
    }
    this.emit();
  }
  private enqueue<T>(work: () => Promise<T>): Promise<T> {
    const result = this.tail.catch(() => undefined).then(work);
    this.tail = result;
    return result;
  }
  update(body: string, relativePath = this.current.relativePath, title = this.current.title) {
    this.current = { ...this.current, body, tags: inlineTags(body), relativePath, ...(title === undefined ? {} : { title }) };
    if (this.state !== 'conflict' && !this.missingSaveFolder) this.state = this.dirty ? 'idle' : this.writing ? 'saving' : 'saved';
    this.emit();
    void this.recover().catch(error => { this.error = error; this.propertyRejected = false; if (this.state !== 'conflict') this.state = 'error'; this.emit(); });
    clearTimeout(this.timer);
    if (this.dirty && this.state !== 'conflict' && !this.missingSaveFolder) this.timer = setTimeout(() => { void this.save().catch(() => undefined); }, 650);
  }
  recover(): Promise<unknown> {
    if (!this.canDraft || (!this.dirty && !this.hadRecovery)) return Promise.resolve();
    if (this.recoveryQueued) return this.recoveryQueued;
    this.hadRecovery = true;
    return this.recoveryQueued = this.enqueue(async () => {
      this.recoveryQueued = undefined;
      if (this.dirty || key(this.current) !== this.persisted) await this.transport('saveDraft', this.params(this.current));
      else if (this.hadRecovery) {
        // Undo can return to the saved source while an older recovery still exists.
        await this.transport('saveDraft', { ...this.params(this.current), pendingProperties: [], title: '', body: '', tags: [], baseHash: null });
        this.hadRecovery = this.dirty;
      }
    });
  }
  private params(draft: Draft): Record<string, unknown> {
    const { id, title, baseHash, relativePath, vaultBinding, draftKey, recoveredFrom } = draft;
    const empty = !baseHash && !title?.trim() && !draft.body.trim() && !this.hasPropertyInput(draft);
    const body = empty ? '' : draft.body, tags = empty ? [] : draft.tags;
    const pendingProperties = draft.pendingProperties?.map(change => ({ ...change, id, baseHash: baseHash ?? '' }));
    return { ...(pendingProperties?.length ? { pendingProperties } : {}), id, ...(title === undefined ? {} : { title }), body, tags, ...(!empty && draft.inheritedTags?.length ? { inheritedTags: draft.inheritedTags } : {}), baseHash, relativePath, ...(vaultBinding ? { vaultBinding } : {}), ...(draftKey ? { draftKey } : {}), ...(recoveredFrom ? {recoveredFrom} : {}) };
  }
  changeProperty(change: PropertyChange): Promise<void> {
    this.current = { ...this.current, pendingProperties: [...this.current.pendingProperties ?? [], structuredClone(change)] };
    this.emit();
    // An empty field alone does not create a new page.
    if (!this.dirty) return Promise.resolve();
    this.propertyRecovery = true;
    // Preserve intent before attempting any source write.
    void this.recover().catch(error => { if (this.state !== 'conflict') this.failed(error); });
    return this.enqueue(async () => {
      if (this.state === 'conflict' || (this.state === 'error' && !this.propertyRejected)) throw this.error;
      await this.drain(true);
    });
  }
  setCreatedAt(createdAt: string): Promise<void> {
    return this.enqueue(async () => {
      await this.drain();
      const {id, baseHash, vaultBinding} = this.current;
      if (!baseHash) throw new Error('请先保存笔记。');
      let saved:PropertyUpdateResult;
      try {
        saved = await this.transport<PropertyUpdateResult>('setNoteCreatedAt', {id,baseHash,createdAt,vaultBinding,deferWhileIndexing:true});
      } catch (error) {
        if (conflictError(error)) this.failed(error);
        throw error;
      }
      this.current = {...this.current,baseHash:saved.contentHash};
      if (!this.disposed) this.committed(saved);
      this.emit();
    });
  }
  private async saveBody(): Promise<void> {
    if (!this.bodyDirty) return;
    const snapshot = { ...this.current };
    this.writing = true;
    this.state = 'saving'; this.emit();
    try {
      if (this.canDraft) await this.transport('saveDraft', this.params(snapshot));
      const note = await this.transport<Note>('saveNote', {...this.params(snapshot), deferWhileIndexing: true});
      const path = note.relativePath ?? snapshot.relativePath;
      const title = note.title ?? snapshot.title, body = note.body ?? snapshot.body;
      this.persisted = key({ ...snapshot, title, body, inheritedTags: undefined, relativePath: path });
      this.current = { ...this.current, title: this.current.title === snapshot.title ? title : this.current.title, body: this.current.body === snapshot.body ? body : this.current.body, inheritedTags: undefined, relativePath: this.current.relativePath === snapshot.relativePath ? path : this.current.relativePath, baseHash: note.contentHash };
      this.hadRecovery = this.dirty;
      this.state = this.dirty ? 'idle' : 'saved'; this.error = null; this.propertyRejected = false;
      // The source bridge removes only the matching recovery. Restore the newest version immediately.
      if (this.dirty && this.canDraft) await this.transport('saveDraft', this.params(this.current));
      if (this.bodyDirty && !this.disposed) {
        clearTimeout(this.timer);
        this.timer = setTimeout(() => { void this.save().catch(() => undefined); }, 650);
      }
      if (!this.disposed) this.committed(note);
      this.emit();
    } catch (error) {
      this.failed(error); throw error;
    } finally { this.writing = false; }
  }
  private async drain(oneProperty = false): Promise<void> {
    if (this.state === 'conflict') throw this.error;
    if (!this.dirty && !this.propertyRecovery && !this.hadRecovery) return;
    let propertyRejected = false;
    try {
      while (this.dirty) {
        await this.saveBody();
        const change = this.current.pendingProperties?.[0];
        if (!change) break;
        if (!this.current.baseHash) throw new Error('请先填写标题或正文并保存。');
        this.state = 'saving'; this.emit();
        if (this.canDraft) await this.transport('saveDraft', this.params(this.current));
        // A prior transaction may have advanced both the note and definition versions.
        let saved:PropertyUpdateResult;
        try { saved = await this.transport<PropertyUpdateResult>('updateNoteProperty', {
          ...change, ...(this.definitionHash && change.definitionHash ? { definitionHash: this.definitionHash } : {}),
          id: this.current.id, baseHash: this.current.baseHash, deferWhileIndexing: true,
          ...(this.current.vaultBinding ? { vaultBinding: this.current.vaultBinding } : {}),
        }); } catch (error) {
          if (isPropertyRejection(error)) {
            // The backend guarantees rejection before any source or schema changes.
            this.current = {...this.current,pendingProperties:this.current.pendingProperties!.slice(1)};
            if (this.canDraft) await this.transport('saveDraft',this.params(this.current));
            propertyRejected = true;
          }
          throw error;
        }
        this.definitionHash = saved.propertyData?.definitionHash;
        this.current = { ...this.current, baseHash: saved.contentHash, pendingProperties: this.current.pendingProperties!.slice(1).map(pending => pending.definitionHash && this.definitionHash ? {...pending,definitionHash:this.definitionHash} : pending) };
        // Never replace current body/title with the snapshot from a property response.
        if (!this.disposed) this.committed(saved);
        this.emit();
        if (this.canDraft) await this.transport('saveDraft', this.params(this.current));
        if (oneProperty) break;
      }
      if (!this.dirty && (this.propertyRecovery || this.hadRecovery) && this.canDraft) {
        await this.transport('saveDraft', { ...this.params(this.current), pendingProperties: [], title: '', body: '', tags: [], baseHash: null });
      }
      if (!this.dirty) { this.propertyRecovery = false; this.hadRecovery = false; }
      this.state = this.dirty ? 'idle' : 'saved'; this.error = null; this.propertyRejected = false; this.emit();
    } catch (error) {
      this.failed(error, propertyRejected); throw error;
    }
  }
  save(folder?: string): Promise<void> {
    clearTimeout(this.timer);
    return this.enqueue(() => {
      if (folder !== undefined && this.missingSaveFolder) {
        const name = this.current.relativePath?.split('/').pop() ?? `${this.current.id}.md`;
        this.current = { ...this.current, relativePath: folder ? `${folder}/${name}` : name };
      }
      return this.drain();
    });
  }
  async flush(folder?: string) {
    await this.save(folder);
    // Input may have changed while the first write was in flight.
    while (this.dirty) await this.save();
  }
  replace(initial: Draft, clearRecovery = false) {
    clearTimeout(this.timer);
    if (this.isolateDrafts) initial = {...initial,draftKey:`${this.draftSession}:${initial.id}`,recoveredFrom:initial.id === this.current.id ? this.current.recoveredFrom : undefined};
    this.current = { ...initial, tags: inlineTags(initial.body) };
    this.persisted = initial.baseHash && !clearRecovery ? key(this.current) : '';
    this.hadRecovery = clearRecovery;
    this.propertyRecovery = Boolean(initial.pendingProperties?.length);
    this.definitionHash = undefined;
    this.state = 'idle'; this.error = null; this.propertyRejected = false; this.emit();
  }
  activate() { this.disposed = false; }
  dispose() { this.disposed = true; clearTimeout(this.timer); }
}

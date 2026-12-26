import type { KnowledgeNote } from '@memocard/contracts/knowledge';
import { request } from './bridge';
import { createId } from './uuid';

export type Scope = { vaultId: string; vaultBinding: string };
export type Run = (work: () => Promise<unknown>) => Promise<void>;
export function noteName(note: KnowledgeNote) { return note.title || note.relativePath.replace(/\.md$/i, ''); }
export function patch(scope: Scope, note: KnowledgeNote, name: string, value: string) {
  return request('updateNoteProperty', { ...scope, id: note.id, baseHash: note.contentHash, name,
    type: name === 'mc_review' ? 'date' : 'text', value, create: !Object.hasOwn(note.fields, name) });
}

export function saveReviewed(scope: Scope, note: KnowledgeNote, body: string) {
  return request('saveNote', { ...scope, id: note.id, baseHash: note.contentHash, body, tags: note.tags,
    draftKey: createId() + ':' + note.id });
}

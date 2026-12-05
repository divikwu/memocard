import type { Note, NoteProperties, PropertyLayout } from '@memocard/contracts';

export type RecentNote = {
  note: Note & {vaultBinding?: string};
  checkedAt: number;
  properties?: NoteProperties;
  layout?: PropertyLayout;
};

// One cache per connected workspace. Populated by full detail reads and successful editor commits.
export class RecentNotes {
  private entries = new Map<string, RecentNote>();

  match(summary: Note | undefined) {
    if (!summary) return;
    const entry = this.entries.get(summary.id);
    if (entry && entry.note.contentHash === summary.contentHash && entry.note.relativePath === summary.relativePath
      && Date.now() - entry.checkedAt < 60_000) return entry;
  }

  remember(note: RecentNote['note']) {
    const previous = this.entries.get(note.id);
    const entry = previous?.note.contentHash === note.contentHash && previous.note.relativePath === note.relativePath
      ? previous : {note, checkedAt: Date.now()};
    entry.note = note;
    entry.checkedAt = Date.now();
    this.entries.delete(note.id);
    this.entries.set(note.id, entry);
    if (this.entries.size > 12) this.entries.delete(this.entries.keys().next().value!);
    return entry;
  }

  forget(id: string) { this.entries.delete(id); }
}

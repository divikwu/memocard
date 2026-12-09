import { Extension, type Editor } from '@tiptap/react';
import { EditorState, Plugin, PluginKey, type Transaction } from '@tiptap/pm/state';
import { closeHistory } from '@tiptap/pm/history';
import type { Node, Schema } from '@tiptap/pm/model';
import { Step, StepResult } from '@tiptap/pm/transform';
import type { PropertyChange } from '@memocard/contracts';
import { editRichStructure } from './rich-blocks';
import { initialNoteSelection } from './rich-block-selection';

export type NoteEdit = { title?: string; properties: Record<string, PropertyChange> };
const noteHistory = new PluginKey<NoteEdit>('noteHistory');

// A title or property edit belongs in the same undo stack as typing, but must
// leave the body document intact so ProseMirror keeps its mounted node views.
class NoteEditStep extends Step {
  constructor(readonly before: NoteEdit, readonly after: NoteEdit) { super(); }
  apply(doc: Node) { return StepResult.ok(doc); }
  invert() { return new NoteEditStep(this.after, this.before); }
  map() { return this; }
  toJSON() { return { stepType: 'memocardNoteEdit', before: this.before, after: this.after }; }
  static fromJSON(_schema: Schema, json: { before: NoteEdit; after: NoteEdit }) {
    return new NoteEditStep(json.before, json.after);
  }
}
Step.jsonID('memocardNoteEdit', NoteEditStep);

export function seedNoteHistory(tr: Transaction, title?: string) {
  return tr.setMeta(noteHistory, { title, properties: {} });
}

export const RichNoteHistory = Extension.create({
  name: 'noteHistory',
  addProseMirrorPlugins: () => [new Plugin<NoteEdit>({
    key: noteHistory,
    state: {
      init: () => ({ properties: {} }),
      apply(tr, current) {
        for (const step of tr.steps) if (step instanceof NoteEditStep) current = step.after;
        return tr.getMeta(noteHistory) ?? current;
      },
    },
  })],
});

export function readNoteEdit(tr: Transaction, state: EditorState) {
  // A grouped undo can apply several title steps in one transaction.
  const first = tr.steps.find(step => step instanceof NoteEditStep);
  if (first) return { previous: first.before, next: noteHistory.getState(state)! };
}

const titleGroups = new WeakMap<Editor, { doc: Node; edit: NoteEdit; time: number }>();

export function changeNoteTitle(editor: Editor, title: string) {
  if (!editor.isEditable || editor.view.composing) return;
  const before = noteHistory.getState(editor.state)!;
  if (before.title === title) return;
  const previous = titleGroups.get(editor), tr = editor.state.tr;
  if (previous?.doc !== tr.doc || previous.edit !== before || tr.time - previous.time >= 500) closeHistory(tr);
  const after = { ...before, title };
  // Title steps have no document ranges. A shared composition groups adjacent keystrokes.
  editor.view.dispatch(tr.step(new NoteEditStep(before, after)).setMeta('composition', -1));
  titleGroups.set(editor, { doc: tr.doc, edit: after, time: tr.time });
}

export function endNoteTyping(editor: Editor) {
  titleGroups.delete(editor);
  editor.view.dispatch(closeHistory(editor.state.tr));
}

export function changeNoteProperty(editor: Editor, change: PropertyChange, previous: PropertyChange) {
  if (!editor.isEditable || editor.view.composing) return false;
  const current = noteHistory.getState(editor.state)!;
  if (JSON.stringify(previous.value) === JSON.stringify(change.value)) return false;
  const before = { ...current, properties: { ...current.properties, [change.name]: previous } };
  const after = { ...current, properties: { ...current.properties, [change.name]: change } };
  editRichStructure(editor, () => editor.view.dispatch(editor.state.tr.step(new NoteEditStep(before, after))));
  return true;
}

// A reload, copy, or library schema operation establishes a new page history boundary.
export function resetNoteHistory(editor: Editor, title?: string, replacement?: Node) {
  titleGroups.delete(editor);
  const { doc, selection, plugins } = editor.state;
  const state = EditorState.create({ doc: replacement ?? doc, selection: replacement ? initialNoteSelection(replacement) : selection, plugins });
  editor.view.updateState(state.apply(seedNoteHistory(state.tr, title)));
}

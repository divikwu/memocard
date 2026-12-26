import { linkCandidates } from './link-candidates.ts';
import type { KnowledgeNote } from './knowledge.ts';

export const relationTypes = ['相关', '支持', '反驳', '引用', '延伸'] as const;
export type Relation = typeof relationTypes[number];
export type NoteLink = {
  from: string; to?: string; target: string; relation: Relation; line: number; fragment: string;
  status: 'resolved' | 'ambiguous' | 'missing' | 'missingFragment' | 'ambiguousFragment';
  targetLine?: number; passage?: string;
};

function markdownLines(body: string) {
  const stripped = body.replace(/<!--[\s\S]*?(?:-->|$)/g, match => match.replace(/[^\n]/g, ' '));
  let fence = '';
  return stripped.split(/\r?\n/).map((text, index) => {
    const marker = /^ {0,3}(`{3,}|~{3,})/.exec(text)?.[1];
    if (fence || marker) {
      if (!fence) fence = marker!;
      else if (marker?.startsWith(fence) && text.trim() === marker) fence = '';
      return { line: index + 1, text: '' };
    }
    return { line: index + 1, text: /^(?: {4}|\t)/.test(text) ? '' : text.replace(/(`+).*?\1/g, '') };
  });
}

export function buildLinks(notes: KnowledgeNote[]) {
  const byPath = new Map(notes.map(note => [note.relativePath, note]));
  const paths = [...byPath.keys()];
  const links: NoteLink[] = [];
  for (const from of notes) {
    if (!from.body.includes('[')) continue;
    for (const { line, text } of markdownLines(from.body)) {
      const pattern = /(?<![!\\])\[\[([^\]\n|]+)(?:\|[^\]\n]*)?\]\]|(?<![!\\])\[[^\]\n]*\]\(([^\s)]+)\)/g;
      for (const match of text.matchAll(pattern)) {
        const wiki = Boolean(match[1]);
        const target = (match[1] ?? match[2]!).trim();
        if (!wiki && /^(?:\w+:|\/\/)/.test(target)) continue;
        const [raw, fragment = ''] = target.split('#', 2);
        const prefix = text.slice(0, match.index).trimEnd().replace(/[:：]$/, '');
        const relation = relationTypes.find(key => prefix.endsWith(key)) ?? '相关';
        const candidates = raw ? linkCandidates(raw, from.relativePath, paths, wiki) : [from.relativePath];
        const link: NoteLink = { from: from.id, target, relation, line, fragment, status: candidates.length ? 'ambiguous' : 'missing' };
        if (candidates.length === 1) {
          const note = byPath.get(candidates[0]!)!;
          link.to = note.id;
          link.status = 'resolved';
          if (fragment) {
            const hits = markdownLines(note.body).filter(row => fragment.startsWith('^')
              ? row.text.trim().split(/\s+/).at(-1) === fragment
              : /^#{1,6}\s/.test(row.text) && row.text.replace(/^#{1,6}\s+/, '').trim() === fragment);
            if (hits.length === 1) {
              link.targetLine = hits[0]!.line;
              link.passage = hits[0]!.text.trim().slice(0, 480);
            } else link.status = hits.length ? 'ambiguousFragment' : 'missingFragment';
          }
        }
        links.push(link);
      }
    }
  }
  return links;
}

export function relations(notes: KnowledgeNote[], id: string, links = buildLinks(notes)) {
  const note = notes.find(n => n.id === id);
  const outgoing = links.filter(l => l.from === id);
  const incoming = links.filter(l => l.to === id);
  const linked = new Set([...outgoing.map(l => l.to), ...incoming.map(l => l.from), id]);
  const suggestions = note ? notes.flatMap(other => {
    if (linked.has(other.id)) return [];
    const reasons = note.tags.filter(tag => other.tags.includes(tag)).map(tag => '#' + tag);
    if (note.fields.mc_project && note.fields.mc_project === other.fields.mc_project) reasons.push('同一项目 ' + note.fields.mc_project);
    if (other.title && other.title.length > 1 && note.body.includes(other.title)) reasons.push('正文提及 ' + other.title);
    return reasons.length ? [{ id: other.id, relativePath: other.relativePath, reasons, pending: true }] : [];
  }).sort((a, b) => b.reasons.length - a.reasons.length).slice(0, 8) : [];
  return { outgoing, incoming, suggestions };
}

export function blockReferences(note: KnowledgeNote) {
  return markdownLines(note.body).flatMap(({ text }) => {
    const block = /(?:^|\s)(\^[\p{L}\d-]+)\s*$/u.exec(text);
    return block ? [block[1]!] : [];
  });
}

export function linkBody(source: KnowledgeNote, target: KnowledgeNote, relation: Relation, fragment = '') {
  const path = target.relativePath;
  if (/[\[\]#|\r\n]/.test(path) || linkCandidates(path.trim(), source.relativePath, [path], true)[0] !== path) {
    throw new Error('此文件路径不适合自动插入 Wiki 链接。');
  }
  if (fragment && blockReferences(target).filter(block => block === fragment).length !== 1) {
    throw new Error('目标段落已变化或不唯一。');
  }
  const newline = source.body.includes('\r\n') ? '\r\n' : '\n';
  const line = relation + '：[[' + path + (fragment ? '#' + fragment : '') + ']]';
  const body = source.body + newline + newline + line;
  if (markdownLines(body).at(-1)?.text !== line) throw new Error('链接无法识别，请先检查文件名、代码块和注释。');
  return body;
}

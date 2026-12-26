import type { KnowledgeNote } from '@memocard/contracts/knowledge';
import { buildLinks, relations } from '@memocard/contracts/links';

export const topics = ['待整理', '缺正文', '重复或相似', '潜在矛盾', '未完成', '值得重看', '关联建议'] as const;
export type Topic = typeof topics[number];
export type Finding = { key: string; topic: Topic; reason: string; note: KnowledgeNote; other?: KnowledgeNote };

function shingles(text: string) {
  const body = text.toLowerCase().replace(/[\s\p{P}]/gu, '').slice(0, 4096);
  return new Set(Array.from({ length: body.length - 2 }, (_, i) => body.slice(i, i + 3)));
}

// Surface opposite statements as a question, including quotes and examples.
// Never infer which statement is true or belongs to the user.
function claims(text: string) {
  return [...text.matchAll(/(?:^|[。！？\n])([^。！？\n]{0,60}?)(不支持|支持|不应该|应该|禁止|允许|不采用|采用)([^。！？\n]{2,60})/g)]
    .map(([, prefix, verb, tail]) => ({ key: prefix!.trim() + verb!.replace(/^不/, '').replace('禁止', '允许') + tail!.trim(),
      statement: verb + tail!, negative: /^(不|禁止)/.test(verb!) }));
}

export function findings(notes: KnowledgeNote[], today = new Date().toISOString().slice(0, 10)) {
  const list: Finding[] = [];
  const links = buildLinks(notes);
  const byId = new Map(notes.map(note => [note.id, note]));
  const seen = new Set<string>();
  const index = new Map<string, number[]>(), spans: Set<string>[] = [];
  const assertions = new Map<string, { note: KnowledgeNote; negative: boolean; statement: string }>();
  for (const [i, note] of notes.entries()) {
    const add = (topic: Topic, reason: string, other?: KnowledgeNote) => {
      const key = [topic, note.id, note.contentHash, other?.id, other?.contentHash].join('/');
      if (!seen.has(key)) list.push({ topic, key, note, reason, other });
      seen.add(key);
    };
    if (!note.propertiesReadOnly && !note.tags.length && !note.fields.mc_kind && !note.fields.mc_project &&
      note.types.mc_kind !== 'unsupported' && note.types.mc_project !== 'unsupported') add('待整理', '没有标签、类型或所属项目');
    const text = note.body.trim();
    if (!text) add('缺正文', '正文为空，标题和其他属性仍保留');
    if (/^\s*[-*+] \[ \]/m.test(text) || ['草稿', '进行中'].includes(String(note.fields.mc_stage))) add('未完成', '有未勾选任务或创作状态尚未完成');
    const date = String(note.fields.mc_review ?? '').slice(0, 10);
    if (date && date <= today) add('值得重看', '已到回顾日期 ' + date);
    const related = relations(notes, note.id, links);
    for (const link of related.outgoing.filter(link => link.status !== 'resolved')) add('待整理', '请检查失效或重名的引用 ' + link.target);
    for (const suggestion of related.suggestions) {
      const other = byId.get(suggestion.id)!;
      if (!seen.has(['关联建议', other.id, other.contentHash, note.id, note.contentHash].join('/'))) {
        add('关联建议', suggestion.reasons.join(' · '), other);
      }
    }
    for (const claim of claims(text)) {
      const earlier = assertions.get(claim.key);
      if (earlier && earlier.note !== note && earlier.negative !== claim.negative) {
        add('潜在矛盾', '请对照上下文和来源核实「' + earlier.statement + '」与「' + claim.statement + '」', earlier.note);
      }
      assertions.set(claim.key, { ...claim, note });
    }
    const grams = shingles(text);
    spans.push(grams);
    const overlap = new Map<number, number>();
    for (const token of grams) {
      const past = index.get(token) ?? [];
      for (const j of past) overlap.set(j, 1 + (overlap.get(j) ?? 0));
      if (past.length < 64) past.push(i);
      index.set(token, past);
    }
    for (const [j, count] of overlap) {
      const fraction = count / (grams.size + spans[j]!.size - count);
      if (text === notes[j]!.body.trim()) add('重复或相似', '去除首尾空白后正文相同', notes[j]);
      else if (count >= 6 && fraction >= 0.65) add('重复或相似', '开头连续三字片段重合 ' + Math.round(fraction * 100) + '%', notes[j]);
    }
  }
  return list;
}

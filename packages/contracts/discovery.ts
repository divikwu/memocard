import { evidenceKey, origins, paragraphs, type KnowledgeNote } from './knowledge.ts';
import { buildLinks } from './links.ts';

type Vector = Map<string, number>;
type Encoder = (text: string) => Vector;
export type DiscoveryQuery = {
  query?: string; relatedTo?: string; fields?: Record<string, string>; from?: string; to?: string; limit?: number;
  lexicalOnly?: boolean;
};
export type DiscoveryHit = {
  id: string; title: string; sourceUrl: string; line: number | null; passage: string; reasons: string[]; score: number;
  sourceKey: string | null; sameSource: string[]; attribution: string; confirmedDecision: boolean;
};
export type Discovery = { mode: 'local-ppmi' | 'lexical'; fallback?: string; results: DiscoveryHit[] };

function cosine(a: Vector, b: Vector) {
  let sum = 0;
  for (const [key, weight] of b) sum += (a.get(key) ?? 0) * weight;
  return sum;
}
const localModel = async () => (await import('./local-embeddings.ts')).embed;

export async function discover(notes: KnowledgeNote[], input: DiscoveryQuery, load: () => Promise<Encoder> = localModel): Promise<Discovery> {
  const seed = input.relatedTo ? notes.find(n => n.id === input.relatedTo) : undefined;
  if (input.relatedTo && !seed) throw new Error('参照笔记不可用。');
  const query = input.query?.trim().toLowerCase() ?? '';
  const text = query || (seed ? (seed.title ?? '') + ' ' + seed.body : '');
  const model = input.lexicalOnly ? undefined : await load().catch(() => undefined);
  const vector = model?.(text);
  const semantic = !!vector?.size;
  const linked = new Set<string>();
  if (seed) for (const edge of buildLinks(notes)) {
    if (edge.to === seed.id) linked.add(edge.from);
    if (edge.from === seed.id && edge.to) linked.add(edge.to);
  }
  const hits: DiscoveryHit[] = [];
  for (const note of notes) {
    if (note.id === seed?.id || (input.from && Date.parse(note.createdAt) < Date.parse(input.from)) ||
        (input.to && Date.parse(note.createdAt) >= Date.parse(input.to))) continue;
    if (!Object.entries(input.fields ?? {}).every(([key, value]) => [note.fields[key]].flat().some(v => String(v) === value))) continue;
    const reasons: string[] = [];
    let score = 0;
    if (linked.has(note.id)) { score += 55; reasons.push('已有显式链接'); }
    if (seed && seed.fields.mc_project && seed.fields.mc_project === note.fields.mc_project) { score += 20; reasons.push('同一项目'); }
    const title = note.title ?? note.relativePath;
    if (query && title.toLowerCase().includes(query)) { score += 140; reasons.push('标题命中'); }
    const fields = Object.entries(note.fields).filter(([key]) => key !== 'mc_origins');
    if (query && fields.some(([,value]) => String(value).toLowerCase().includes(query))) { score += 45; reasons.push('属性命中'); }
    if (query && note.tags.some(tag => tag.toLowerCase().includes(query))) { score += 40; reasons.push('标签命中'); }
    const lines = paragraphs(note.body);
    let best: { line: number; text: string } | undefined;
    let rank = 0;
    for (const row of [{ line: 0, text: title }, ...lines]) {
      const exact = row.line > 0 && query && row.text.toLowerCase().includes(query);
      const similarity = semantic ? cosine(vector!, model!(row.text)) : 0;
      const value = exact ? 120 : similarity >= 0.38 ? similarity * 65 : 0;
      if (value > rank) { best = row; rank = value; }
    }
    if (rank) { score += rank; reasons.push(rank === 120 ? '原文命中' : '本地语义相近'); }
    if (!score && (text || !Object.keys(input.fields ?? {}).length && !input.from && !input.to)) continue;
    if (Object.keys(input.fields ?? {}).length) reasons.push('符合属性筛选');
    if (input.from || input.to) reasons.push('符合创建时间');
    // Metadata or a relation may match without a matching passage. Never
    // attach the first paragraph's attribution to the whole note.
    const row = best?.line ? best : undefined;
    const mark = origins(note).passages.find(item => item.line === row?.line);
    const key = mark?.sourceKey || evidenceKey(String(note.fields.mc_source ?? '')) || null;
    const offset = Math.max(0, (row?.text.toLowerCase().indexOf(query) ?? 0) - 90);
    hits.push({ id: note.id, title, sourceUrl: note.sourceUrl, score: Math.round(score), reasons,
      line: row?.line || null, passage: row?.text.slice(offset, offset + 360) ?? '', sourceKey: key,
      sameSource: [], attribution: mark?.kind ?? 'unknown', confirmedDecision: mark?.confirmedDecision ?? false });
  }
  const grouped = new Map<string, DiscoveryHit>();
  const results: DiscoveryHit[] = [];
  for (const hit of hits.sort((a,b) => b.score - a.score || a.id.localeCompare(b.id))) {
    const prior = hit.sourceKey && grouped.get(hit.sourceKey);
    if (prior) { prior.sameSource.push(hit.id); continue; }
    if (hit.sourceKey) grouped.set(hit.sourceKey, hit);
    results.push(hit);
  }
  return { mode: semantic ? 'local-ppmi' : 'lexical', fallback: semantic ? undefined : input.lexicalOnly ? 'disabled' : model ? 'noVector' : 'unavailable',
    results: results.slice(0, input.limit ?? 30) };
}

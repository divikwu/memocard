// Pure code shared by the stdio adapter and both Web storage modes.
export type KnowledgeNote = {
  id: string; title?: string; relativePath: string; sourceUrl: string; contentHash: string;
  createdAt: string; updatedAt: string; tags: string[]; access: 'read' | 'write';
  propertiesReadOnly?: boolean;
  fields: Record<string, string | boolean | string[]>; types: Record<string, string>; body: string;
};

export const knowledgeFields = {
  mc_kind: '类型', mc_source: '来源', mc_stage: '创作状态', mc_project: '项目', mc_review: '回顾日期',
};
export const kinds = {
  experience: '本人经历', opinion: '本人观点', external: '外部引用', ai: 'AI 建议', example: '假设示例', decision: '本人确认的决定',
};
export type Origin = { kind: keyof typeof kinds; quote: string; source: string };

export function parseOrigins(value: unknown): Origin[] | null {
  if (value === undefined || value === '') return [];
  if (typeof value !== 'string') return null;
  try {
    const rows: unknown = JSON.parse(value);
    if (!Array.isArray(rows) || !rows.every(row => row && typeof row.kind === 'string' &&
      Object.keys(row).length === 3 && Object.hasOwn(kinds, row.kind) &&
      typeof row.quote === 'string' && row.quote.trim() && typeof row.source === 'string')) return null;
    return rows.map(({ kind, quote, source }) => ({ kind, quote, source }));
  } catch { return null; }
}

export function paragraphs(body: string) {
  return body.split(/\r\n|[\n\r\v\f\u0085\u2028\u2029]/).map((line, index) => ({ line: index + 1, text: line.trim() })).filter(p => p.text);
}

export function evidenceKey(value: string) {
  return value.normalize('NFC').trim().replace(/\s+/g, ' ').replace(/\/$/, '');
}

export function origins(note: KnowledgeNote) {
  const rows = note.types.mc_origins && note.types.mc_origins !== 'text' ? null : parseOrigins(note.fields.mc_origins);
  const positions = new Map<string, number | null>();
  const classifications = new Map<string, string>();
  if (rows?.length) {
    for (const row of rows) {
      const existing = classifications.get(row.quote);
      classifications.set(row.quote, existing && existing !== row.kind ? 'conflict' : row.kind);
    }
    for (const { text, line } of paragraphs(note.body)) {
      if (classifications.has(text)) positions.set(text, positions.has(text) ? null : line);
    }
  }
  const sources = new Set<string>();
  const passages = (rows ?? []).map(row => {
    const line = classifications.get(row.quote) === row.kind ? positions.get(row.quote) ?? null : null;
    const source = evidenceKey(row.source || String(note.fields.mc_source || ''));
    const verified = line !== null;
    if (verified && source) sources.add(source);
    return { ...row, line, sourceKey: source || null,
      status: verified ? 'anchored' : 'needsReview', confirmedDecision: verified && row.kind === 'decision' };
  });
  return { attribution: !rows ? 'invalid' : !rows.length ? 'unknown' : 'annotated', passages, sourceKeys: [...sources] };
}

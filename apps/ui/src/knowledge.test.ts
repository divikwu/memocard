import { describe, expect, it } from 'vitest';
import { discover } from '@memocard/contracts/discovery';
import { origins, type KnowledgeNote } from '@memocard/contracts/knowledge';
import { buildLinks, linkBody, relations } from '@memocard/contracts/links';
import { findings, topics } from './knowledge-maintenance';

export function example(id: string, body: string, path = id + '.md'): KnowledgeNote {
  return { id, relativePath: path, sourceUrl: 'memocard://note/' + id, body, title: id, fields: {}, types: {}, contentHash: id,
    tags: [], access: 'write', createdAt: '2020-01-01T00:00:00Z', updatedAt: '2020-01-01T00:00:00Z' };
}

describe('knowledge passages and graph', () => {
  it('does not promote repeats or ambiguous and stale paragraphs to decisions', () => {
    const n = example('a', '模型假设\n个人决定\n模型建议');
    expect(origins(n).attribution).toBe('unknown');
    n.fields.mc_origins = JSON.stringify([{ kind: 'example', quote: '模型假设', source: '来源A' },
      { kind: 'decision', quote: '个人决定', source: '' }, { kind: 'ai', quote: '模型建议', source: '来源A' }]);
    expect(origins(n).sourceKeys).toEqual(['来源A']);
    expect(origins(n).passages.map(p => p.confirmedDecision)).toEqual([false, true, false]);
    n.body += '\n个人决定';
    expect(origins(n).passages[1]?.confirmedDecision).toBe(false);
    n.body = '另一个版本';
    expect(origins(n).passages.every(p => !p.confirmedDecision)).toBe(true);
  });
  it('never attributes a metadata-only hit to an unrelated decision or rewrites unfamiliar annotation data', async () => {
    const n = example('harbor', '确认保留渡口\nAI 小样');
    const row = { kind: 'decision', quote: '确认保留渡口', source: '会议' };
    n.fields.mc_origins = JSON.stringify([row]);
    expect((await discover([n], { query: 'harbor', lexicalOnly: true })).results[0]).toMatchObject({
      line: null, passage: '', attribution: 'unknown', confirmedDecision: false,
    });
    for (const invalid of [{ ...row, kind: ['decision'] }, { ...row, annotationVersion: 3 }]) {
      n.fields.mc_origins = JSON.stringify([invalid]);
      expect(origins(n)).toMatchObject({ attribution: 'invalid', passages: [] });
    }
  });
  it('resolves typed edges and fragment lines without guessing missing or ambiguous destinations', () => {
    const first = example('a', '支持：[[b#^river|beta]]\n[[b#Heading]]\n[[b#missing]]\n[[same]]\n`[[code]]`\n~~~\n[[demo]]\n~~~');
    const b = example('b', '# Heading\n河流 ^river');
    const rows = [first, b, example('x', '', 'x/same.md'), example('y', '', 'y/same.md')];
    expect(buildLinks(rows).map(l => l.status)).toEqual(['resolved', 'resolved', 'missingFragment', 'ambiguous']);
    expect(relations(rows, 'b').incoming[0]).toMatchObject({ targetLine: 2, passage: '河流 ^river', relation: '支持' });
    b.relativePath = 'moved/b.md';
    expect(buildLinks(rows)[0]!.to).toBe('b');
    b.relativePath = 'moved/c.md';
    expect(buildLinks(rows)[0]!.status).toBe('missing');
    expect(buildLinks([first])[0]!.status).toBe('missing');
    expect(linkBody(first, b, '反驳', '^river')).toContain('反驳：[[moved/c.md#^river]]');
  });
  it('refuses links inside code, ambiguous blocks and paths that cannot resolve', () => {
    const a = example('a', '内容');
    for (const body of ['段落 ^b\n另一段 ^b', '~~~\n样例 ^b\n~~~', '正文 \x60^b\x60']) {
      expect(() => linkBody(a, example('b', body), '引用', '^b')).toThrow();
    }
    expect(() => linkBody(a, example('b', '', 'bad:path.md'), '相关')).toThrow();
    expect(() => linkBody(example('a', '~~~\n未闭合'), example('b', ''), '相关')).toThrow();
  });
  it('explains all maintenance categories while leaving sources unchanged', () => {
    const a = example('a', '应该保留渡口。\n- [ ] 再观察');
    a.fields.mc_review = '2023-10-01'; a.tags = ['海湾'];
    const b = example('b', '不应该保留渡口。'); b.tags = ['海湾'];
    const rows = [a, b, example('c', a.body), example('d', '')];
    const before = JSON.stringify(rows);
    const hints = findings(rows, '2025-01-01');
    expect(new Set(hints.map(h => h.topic))).toEqual(new Set(topics));
    expect(hints.every(h => h.reason.length > 0)).toBe(true);
    expect(JSON.stringify(rows)).toBe(before);
  });
});

describe('offline distributional discovery', () => {
  it('retrieves disjoint wording, exact first, and folds repeated AI sources without asserting a decision', async () => {
    const a = example('old', '旧稿\n周末租了一辆单车。');
    a.fields.mc_origins = JSON.stringify([{ kind: 'example', quote: '周末租了一辆单车。', source: '模型演示' }]);
    const b = { ...a, id: 'reprint' };
    const c = example('exact', '检查自行车');
    const rows = [a, b, c, example('other', '烹饪米饭')];
    const result = await discover(rows, { query: '自行车' });
    expect(result.mode).toBe('local-ppmi');
    expect(result.results.map(hit => hit.id)).toEqual(['exact', 'old']);
    expect(result.results[1]).toMatchObject({ line: 2, attribution: 'example', sameSource: ['reprint'], confirmedDecision: false });
    expect((await discover(rows, { query: 'nothing-is-relevant' })).results).toEqual([]);
    const missing = await discover(rows, { query: '自行车' }, async () => { throw new Error('offline'); });
    expect(missing).toMatchObject({ mode: 'lexical', fallback: 'unavailable', results: [{ id: 'exact' }] });
    expect((await discover([c], { query: '单车', lexicalOnly: true })).results).toEqual([]);
    expect((await discover([a], { query: 'bicycle' })).results).toHaveLength(1);
  });
  it('locates new material by old idea and respects time, property and visibility', async () => {
    const a = example('seed', '周五去拍照\n[[other]]');
    const b = example('new', '摄影');
    b.fields.mc_project = '试验'; b.createdAt = '2026-12-20T00:00:00Z';
    const c = example('other', 'Hello');
    const related = await discover([a,b,c], { relatedTo: a.id });
    expect(new Set(related.results.map(hit => hit.id))).toEqual(new Set(['new', 'other']));
    expect((await discover([a,b,c], { relatedTo: a.id, fields: { mc_project: '试验' }, from: '2026-01-01' })).results).toHaveLength(1);
    expect((await discover([a,c], { query: '摄影', from: '2026-01-01' })).results).toHaveLength(0);
    await expect(discover([b,c], { relatedTo: a.id })).rejects.toThrow();
  });
});

import { useRef, useState } from 'react';
import { discover, type Discovery as SearchResult } from '@memocard/contracts/discovery';
import { knowledgeFields, kinds, type KnowledgeNote } from '@memocard/contracts/knowledge';
import { Button } from '../components/button';
import { Input } from '../components/input';
import { NativeSelect, NativeSelectOption as Option } from '../components/native-select';

export function Discovery({ notes, select }: { notes: KnowledgeNote[]; select: (id: string) => void }) {
  const [query, setQuery] = useState('');
  const [seed, setSeed] = useState('');
  const [after, setAfter] = useState('');
  const [field, setField] = useState('mc_project');
  const [value, setValue] = useState('');
  const [result, setResult] = useState<SearchResult>();
  const [busy, setBusy] = useState(false);
  const [issue, setIssue] = useState('');
  const generation = useRef(0);
  const invalidate = () => {
    generation.current++;
    setIssue(''); setResult(undefined);
  };
  const search = async () => {
    invalidate();
    const started = generation.current;
    setBusy(true);
    try {
      const from = after ? new Date(after + 'T00:00:00').toISOString() : undefined;
      const found = await discover(notes, { query, relatedTo: seed || undefined, fields: value ? { [field]: value } : undefined, from });
      if (started === generation.current) setResult(found);
    } catch { if (started === generation.current) setIssue('无法读取相关笔记，请重新打开知识整理。'); }
    finally { setBusy(false); }
  };
  return <div className="grid min-w-0 gap-4">
    <form className="grid min-w-0 gap-3" onChange={invalidate} onSubmit={e => { e.preventDefault(); void search(); }}>
      <div className="flex gap-2">
        <Input aria-label="查找相关材料" placeholder="输入词语，或选择一篇旧笔记" value={query} onChange={e => setQuery(e.target.value)} />
        <Button type="submit" disabled={busy || !(query.trim() || seed || after || value)}>查找相关</Button>
      </div>
      <NativeSelect className="w-full" aria-label="参照笔记" value={seed} onChange={e => setSeed(e.target.value)}>
        <Option value="">不限定参照笔记</Option>
        {notes.map(note => <Option key={note.id} value={note.id}>{note.relativePath}</Option>)}
      </NativeSelect>
      <details>
        <summary className="cursor-pointer py-1 text-secondary">按属性和创建时间限定</summary>
        <div className="flex flex-wrap items-center gap-2 pt-2">
          <NativeSelect aria-label="匹配属性" value={field} onChange={e => setField(e.target.value)}>
            {Object.entries(knowledgeFields).map(([key, label]) => <Option key={key} value={key}>{label}</Option>)}
          </NativeSelect>
          <Input aria-label="匹配值" className="min-w-28 flex-1" placeholder="精确属性值" value={value} onChange={e => setValue(e.target.value)} />
          <label className="flex items-center gap-2"><span className="shrink-0">创建自</span><Input type="date" value={after} onChange={e => setAfter(e.target.value)} /></label>
        </div>
      </details>
    </form>
    {issue && <p role="alert">{issue}</p>}
    {busy && <p role="status">正在本机查找…</p>}
    {result && <div className="grid min-w-0 gap-3">
      <p role="status" className="text-secondary">{result.mode === 'local-ppmi' ? '本地语义与字面检索' :
        result.fallback === 'unavailable' ? '本地模型未加载，仅使用字面和条件检索' : '查询没有可用词向量，仅使用字面和条件检索'} · {result.results.length} 条</p>
      {!result.results.length && <p className="py-6 text-center text-secondary">没有找到相关笔记</p>}
      {result.results.map(hit => <div className="grid min-w-0 gap-2 border-t pt-3" key={hit.id}>
        <div className="flex min-w-0 items-center justify-between gap-1">
          <h3 className="truncate font-medium">{hit.title}</h3>
          <Button variant="ghost" size="sm" onClick={() => select(hit.id)}>查看笔记</Button>
        </div>
        {hit.passage && <blockquote className="whitespace-pre-wrap break-words border-l-2 pl-3">{hit.passage}</blockquote>}
        <p className="text-xs text-secondary">{hit.line ? '第 ' + hit.line + ' 行 · ' : ''}{hit.reasons.join(' · ')} · {kinds[hit.attribution as keyof typeof kinds] ?? '归属未知'}</p>
        {hit.sourceKey && <p className="break-all text-xs text-secondary">{hit.sourceKey} · 同源 {1 + hit.sameSource.length} 篇</p>}
      </div>)}
    </div>}
  </div>;
}

import { useEffect, useMemo, useState } from 'react';
import type { KnowledgeNote } from '@memocard/contracts/knowledge';
import { blockReferences, buildLinks, linkBody, relationTypes, relations, type Relation } from '@memocard/contracts/links';
import { request } from '../../src/bridge';
import { errorMessage } from '../../src/error-messages';
import { noteName, saveReviewed, type Run, type Scope } from '../../src/knowledge-actions';
import { findings, topics, type Finding } from '../../src/knowledge-maintenance';
import { Button } from '../components/button';
import { NativeSelect, NativeSelectOption as Option } from '../components/native-select';
import { Textarea } from '../components/textarea';

type Context = { notes: KnowledgeNote[]; scope: Scope; run: Run; select: (id: string) => void };
type Diff = { before: string; current: string };

export function Compare({ before, current, restore = false }: Diff & { restore?: boolean }) {
  const a = before.split('\n'), b = current.split('\n');
  let start = 0, end = 0;
  while (start < Math.min(a.length, b.length) && a[start] === b[start]) start++;
  while (end < Math.min(a.length, b.length) - start && a[a.length - 1 - end] === b[b.length - 1 - end]) end++;
  return <div className="grid min-w-0 gap-3 sm:grid-cols-2">
    {[a, b].map((lines, i) => <div key={i} className="grid min-w-0 content-start gap-2">
      <span className="text-xs text-secondary">{restore ? i ? '当前版本' : '将恢复的版本' : i ? '修改后' : '当前版本'}</span>
      <pre className="max-h-56 overflow-auto whitespace-pre-wrap break-all rounded-control bg-control p-3 font-sans text-sm">
        {lines.slice(Math.max(0, start - 1), start).join('\n')}{start > 0 && '\n'}
        <strong className="font-semibold">{lines.slice(start, lines.length - end).join('\n')}</strong>
        {end > 0 && '\n' + lines[lines.length - end]}
      </pre>
    </div>)}
  </div>;
}

export function EditReview({ note, initial, run, submit, cancel }: {
  note: KnowledgeNote; initial: string; run: Run; submit: (body: string) => Promise<unknown>; cancel: () => void;
}) {
  const [body, setBody] = useState(initial);
  return <div className="grid min-w-0 gap-3">
    <Textarea className="max-h-52" aria-label="修改草案" value={body} onChange={e => setBody(e.target.value)} />
    {note.body !== body && <Compare before={note.body} current={body} />}
    <div className="flex flex-wrap justify-end gap-2">
      <Button variant="ghost" onClick={cancel}>取消修改</Button>
      <Button disabled={!body.trim() || note.body === body} onClick={() => void run(async () => { await submit(body); cancel(); })}>确认修改</Button>
    </div>
  </div>;
}

const sourceLabels: Record<string, string> = {
  mcp: 'MCP 修改', property: '属性修改', restore: '恢复版本', editor: '本机编辑', rename: '改名或引用更新', assistant: '采用助手建议',
};
type Revision = { version: string; source: string; path: string; timestamp: string; contentHash: string; nextHash: string };

export function History({ note, scope, run }: { note: KnowledgeNote; scope: Scope; run: Run }) {
  const [versions, setVersions] = useState<Revision[]>();
  const [choice, choose] = useState('');
  const [comparison, compare] = useState<Diff>();
  const [issue, setIssue] = useState('');
  useEffect(() => {
    let alive = true;
    const input = { ...scope, id: note.id, version: choice, baseHash: note.contentHash };
    const work = choice ? request<Diff>('getRevision', input).then(diff => { if (alive) compare(diff); }) :
      request<{versions: Revision[]}>('listHistory', input).then(result => { if (alive) setVersions(result.versions); });
    void work.catch(error => { if (alive) setIssue(errorMessage(error)); });
    return () => { alive = false; };
  }, [scope, note.id, note.contentHash, choice]);
  return <section className="grid min-w-0 gap-3">
    <p className="text-secondary">本机保留最近 20 份修改前快照，每库上限 48 MiB。恢复会保留当前路径和附件。</p>
    {issue && <p role="alert">{issue}</p>}
    {!issue && (!versions || (choice && !comparison)) && <p role="status">正在读取历史…</p>}
    {versions?.length === 0 && <p>还没有旧版本。</p>}
    {versions?.map(v => <div key={v.version} className="grid min-w-0 gap-3">
      <Button variant="ghost" className="h-auto min-h-10 flex-wrap justify-start" onClick={() => {
        setIssue(''); compare(undefined); choose(choice === v.version ? '' : v.version);
      }}>
        <span>{sourceLabels[v.source] ?? v.source}</span><span className="font-normal text-secondary">{new Date(v.timestamp).toLocaleString()}</span>
        <span className="font-mono text-xs text-secondary">{v.contentHash.slice(0, 8)}</span>
      </Button>
      {choice === v.version && comparison && <>
        <Compare {...comparison} restore />
        <div className="flex flex-wrap justify-end gap-2">
          <Button variant="ghost" onClick={() => choose('')}>取消</Button>
          <Button disabled={v.contentHash === note.contentHash} onClick={() => void run(() => request('restoreRevision', {
            ...scope, id: note.id, baseHash: note.contentHash, version: v.version, confirm: true,
          }))}>确认恢复此版本</Button>
        </div>
      </>}
    </div>)}
  </section>;
}

const states = { missing: '目标不可用', ambiguous: '存在重名', missingFragment: '段落已失效', ambiguousFragment: '段落不唯一', resolved: '' };
export function Links({ note, notes, select, run, scope }: Context & { note: KnowledgeNote }) {
  const graph = useMemo(() => relations(notes, note.id, buildLinks(notes)), [notes, note.id]);
  const [target, setTarget] = useState('');
  const [kind, setKind] = useState<Relation>('相关');
  const [fragment, setFragment] = useState('');
  const [preview, setPreview] = useState('');
  const [issue, setIssue] = useState('');
  const other = notes.find(n => n.id === target);
  const blocks = other ? blockReferences(other) : [];
  return <section className="grid min-w-0 gap-4">
    {(['incoming', 'outgoing'] as const).map(direction => <div className="grid min-w-0 gap-2" key={direction}>
      <h3 className="font-medium">{direction === 'incoming' ? '入链' : '出链'} · {graph[direction].length}</h3>
      {graph[direction].map((link, i) => {
        const neighbor = notes.find(n => n.id === (direction === 'incoming' ? link.from : link.to));
        return <div key={i} className="min-w-0 border-l-2 pl-3">
          <p className="break-all">{link.relation} · {link.target} {states[link.status]}</p>
          {link.targetLine && <blockquote className="break-all text-secondary">第 {link.targetLine} 行 · {link.passage}</blockquote>}
          {neighbor && <Button variant="ghost" className="max-w-full" onClick={() => select(neighbor.id)}><span className="truncate">{neighbor.relativePath}</span></Button>}
        </div>;
      })}
    </div>)}
    {!!graph.suggestions.length && <div className="grid min-w-0 gap-1">
      <h3 className="font-medium">待确认的关联</h3>
      {graph.suggestions.map(option => <Button key={option.id} variant="ghost" className="h-auto min-h-10 flex-wrap justify-start"
        onClick={() => { setTarget(option.id); setFragment(''); setPreview(''); }}>
        <span className="truncate">{option.relativePath}</span><span className="text-secondary">{option.reasons.join(' · ')}</span>
      </Button>)}
    </div>}
    {preview ? <EditReview note={note} initial={preview} run={run} cancel={() => setPreview('')} submit={body => saveReviewed(scope, note, body)} /> : <>
      <div className="flex flex-wrap gap-2">
        <NativeSelect aria-label="关联类型" value={kind} onChange={e => setKind(e.target.value as Relation)}>
          {relationTypes.map(type => <Option key={type}>{type}</Option>)}
        </NativeSelect>
        <NativeSelect className="min-w-32 flex-1" aria-label="目标笔记" value={target} onChange={e => { setTarget(e.target.value); setFragment(''); }}>
          <Option value="">选择目标笔记</Option>
          {notes.filter(n => n.id !== note.id).map(n => <Option key={n.id} value={n.id}>{n.relativePath}</Option>)}
        </NativeSelect>
        {!!blocks.length && <NativeSelect aria-label="目标段落" value={fragment} onChange={e => setFragment(e.target.value)}>
          <Option value="">整篇笔记</Option>
          {[...new Set(blocks)].map(block => <Option key={block} disabled={blocks.indexOf(block) !== blocks.lastIndexOf(block)}>{block}</Option>)}
        </NativeSelect>}
        <Button disabled={!other} onClick={() => {
          try { setIssue(''); setPreview(linkBody(note, other!, kind, fragment)); }
          catch (error) { setIssue(String(error)); }
        }}>预览关联</Button>
      </div>
      {issue && <p role="alert">{issue}</p>}
    </>}
  </section>;
}

function disposition(storageKey: string): Record<string, number> {
  try { return JSON.parse(localStorage.getItem(storageKey) ?? '{}') ?? {}; } catch { return {}; }
}

export function Maintenance({ notes, scope, run, select, storageKey }: Context & { storageKey: string }) {
  const [topic, setTopic] = useState('');
  const [active, setActive] = useState<Finding>();
  const [done, setDone] = useState(() => disposition(storageKey));
  const [issue, setIssue] = useState('');
  const list = useMemo(() => findings(notes), [notes]);
  const shown = list.filter(item => !done[item.key] || done[item.key]! <= Date.now());
  const save = (item: Finding, until: number) => {
    const next = { ...done, [item.key]: until };
    try {
      localStorage.setItem(storageKey, JSON.stringify(Object.fromEntries(list.filter(x => next[x.key]).map(x => [x.key, next[x.key]]))));
      setDone(next); setActive(undefined); setIssue('');
    } catch { setIssue('本机未能保存处理状态。'); }
  };
  const [initial, setInitial] = useState('');
  return <section className="grid min-w-0 gap-4">
    <NativeSelect className="w-full" aria-label="维护类别" value={topic} onChange={e => { setTopic(e.target.value); setActive(undefined); }}>
      <Option value="">全部待核对 · {shown.length}</Option>
      {topics.map(type => <Option key={type} value={type}>{type} · {shown.filter(item => item.topic === type).length}</Option>)}
    </NativeSelect>
    {issue && <p role="alert">{issue}</p>}
    {!shown.some(item => !topic || topic === item.topic) && <p className="py-6 text-center text-secondary">当前没有待核对的建议</p>}
    {shown.filter(item => !topic || item.topic === topic).map(item => <div key={item.key} className="grid min-w-0 gap-2 border-t pt-3">
      <h3 className="font-medium">{item.topic} · {noteName(item.note)}</h3>
      <p className="break-words text-secondary">{item.reason}</p>
      {[item.note, item.other].map(n => n && <details key={n.id} className="min-w-0">
        <summary className="cursor-pointer break-all py-2">{n.relativePath}</summary>
        <div className="max-h-40 overflow-y-auto whitespace-pre-wrap border-l-2 pl-3">{n.body || '正文为空'}</div>
        <Button variant="ghost" onClick={() => select(n.id)}>查看来源与历史</Button>
      </details>)}
      {active?.key === item.key ?
        <EditReview note={active.note} initial={initial} run={run} cancel={() => setActive(undefined)}
          submit={body => saveReviewed(scope, active.note, body)} /> :
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" onClick={() => {
            try {
              setInitial(item.topic === '关联建议' ? linkBody(item.note, item.other!, '相关') : item.note.body);
              setIssue(''); setActive(item);
            } catch (error) { setIssue(String(error)); }
          }}>{item.topic === '关联建议' ? '预览关联' : '审阅修改'}</Button>
          <Button variant="ghost" onClick={() => save(item, Number.MAX_SAFE_INTEGER)}>忽略此版本</Button>
          <Button variant="ghost" onClick={() => save(item, Date.now() + 86400000)}>推迟一天</Button>
        </div>}
    </div>)}
  </section>;
}

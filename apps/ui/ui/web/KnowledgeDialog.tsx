import { Discovery } from './Discovery';
import { ProposalReview, type Proposal } from './ProposalReview';
import { History, Links, Maintenance } from './KnowledgeReview';
import { noteName, patch, type Scope } from '../../src/knowledge-actions';
import { useCallback, useEffect, useMemo, useState } from 'react';
import type { Coverage } from '@memocard/contracts';
import { knowledgeFields, kinds, origins, paragraphs, parseOrigins, type KnowledgeNote, type Origin } from '@memocard/contracts/knowledge';
import { request } from '../../src/bridge';
import { errorMessage } from '../../src/error-messages';
import { Button } from '../components/button';
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from '../components/dialog';
import { Input } from '../components/input';
import { NativeSelect, NativeSelectOption as Option } from '../components/native-select';

type Page = { notes: KnowledgeNote[]; coverage: Coverage; nextCursor?: string };
type Props = Scope & { inbox: boolean; storageKey: string; onClose: () => void; onOpen: (id: string) => void; onChanged: () => void };
type Field = keyof typeof knowledgeFields;
type Save = (name: string, value: string, saved?: () => void) => void;
type Draft = { value: string; original: string };

function Properties({ note, save }: { note: KnowledgeNote; save: Save }) {
  const [field, setField] = useState<Field>('mc_kind');
  const [drafts, setDrafts] = useState<Partial<Record<Field, Draft>>>({});
  const value = String(note.fields[field] ?? '');
  const draft = drafts[field];
  const current = draft?.value ?? value;
  const conflict = !!draft && draft.original !== value && current !== value;
  const compatible = !Object.hasOwn(note.types, field) || note.types[field] === (field === 'mc_review' ? 'date' : 'text');
  const clear = () => setDrafts(prev => ({ ...prev, [field]: undefined }));
  const edit = (text: string) => setDrafts({ ...drafts, [field]: text === value ? undefined : { value: text, original: value } });
  return <section className="grid min-w-0 gap-2">
    <h3 className="font-medium">知识属性</h3>
    <div className="flex flex-wrap gap-2">
      <NativeSelect aria-label="选择属性" value={field} onChange={e => setField(e.target.value as Field)}>
        {Object.entries(knowledgeFields).map(([key, label]) => <Option key={key} value={key}>{label}</Option>)}
      </NativeSelect>
      <Input className="min-w-32 flex-1" aria-label={knowledgeFields[field]} placeholder="未填写" value={current}
        type={field === 'mc_review' && !value.includes('T') ? 'date' : 'text'} disabled={!compatible || note.propertiesReadOnly}
        readOnly={conflict} onChange={e => edit(e.target.value)} />
      <Button className="max-sm:w-full" disabled={!compatible || note.propertiesReadOnly || conflict || current === value}
        onClick={() => save(field, current, clear)}>保存属性</Button>
    </div>
    {conflict && <div className="grid gap-2" role="alert">
      <p>此属性已在其他位置修改。输入框保留了你的草案，当前值为「{value || '未填写'}」。</p>
      <div className="flex flex-wrap gap-2">
        <Button variant="outline" onClick={clear}>使用当前值</Button>
        <Button variant="outline" disabled={!compatible || note.propertiesReadOnly} onClick={() => edit(current)}>保留我的修改</Button>
      </div>
    </div>}
    {note.propertiesReadOnly ? <p role="status" className="text-secondary">原文件使用特殊 YAML，属性与段落来源只读。请在源文件中编辑。</p> : !compatible && <p role="status" className="text-secondary">已有同名属性的类型不同，请在原笔记中编辑。</p>}
    <dl className="flex flex-wrap gap-x-4 gap-y-1 text-sm">
      {Object.entries(knowledgeFields).map(([key, label]) => note.fields[key] ?
        <div className="flex min-w-0 gap-2" key={key}><dt className="shrink-0 text-secondary">{label}</dt><dd className="break-all">{String(note.fields[key])}</dd></div> : null)}
    </dl>
  </section>;
}

function Attribution({ note, save }: { note: KnowledgeNote; save: Save }) {
  const lines = paragraphs(note.body);
  const [quote, setQuote] = useState('');
  const [source, setSource] = useState('');
  const [kind, setKind] = useState<Origin['kind']>('external');
  const rows = parseOrigins(note.fields.mc_origins);
  const marks = origins(note);
  const selected = rows?.find(row => row.quote === quote);
  const ambiguous = lines.filter(line => line.text === quote).length > 1;
  const update = (next: Origin[]) => save('mc_origins', JSON.stringify(next));
  return <section className="grid min-w-0 gap-3">
    <h3 className="font-medium">段落来源</h3>
    {rows === null || marks.attribution === 'invalid' ? <p role="alert">已有标注无法解析，原值已保留。请检查 mc_origins 属性。</p> : <>
      {!rows.length && <p className="text-secondary">{note.propertiesReadOnly ? '暂时无法确认段落来源。' : '未标注的内容来源未知。选择一段原文，记录它的出处。'}</p>}
      {marks.passages.map((row, i) => <div className="grid gap-1 border-l-2 pl-3" key={i}>
        <div className="flex flex-wrap items-center gap-2"><span className="font-medium">{row.line ? kinds[row.kind] : '原文变化或重复，待复核'}</span>
          <span className="break-all text-secondary">{row.sourceKey}</span>
          {!note.propertiesReadOnly && <Button className="ml-auto" size="sm" variant="ghost" onClick={() => update(rows.filter((_, index) => i !== index))}>移除标注</Button>}
        </div>
        <blockquote className="line-clamp-3">{row.quote}</blockquote>
      </div>)}
      {!note.propertiesReadOnly && (lines.length ? <>
        <NativeSelect className="w-full min-w-0" aria-label="原文段落" value={quote} onChange={e => {
          const text = e.target.value;
          const existing = rows.find(row => row.quote === text);
          setQuote(text); setSource(existing?.source ?? ''); setKind(existing?.kind ?? 'external');
        }}>
          <Option value="">选择原文段落</Option>
          {lines.map(line => <Option key={line.line} value={line.text}>{line.line} · {line.text.slice(0, 72)}</Option>)}
        </NativeSelect>
        {quote && <blockquote className="max-h-40 overflow-auto whitespace-pre-wrap border-l-2 pl-3">{quote}</blockquote>}
        {ambiguous && <p role="alert">原文有多处相同段落，请先在原文添加唯一的块标识。</p>}
        <div className="flex flex-wrap gap-2">
          <NativeSelect aria-label="内容归属" value={kind} onChange={e => setKind(e.target.value as Origin['kind'])}>
            {Object.entries(kinds).map(([key, label]) => <Option key={key} value={key}>{label}</Option>)}
          </NativeSelect>
          <Input className="min-w-32 flex-1" aria-label="原始出处" placeholder="原始出处或链接" value={source} onChange={e => setSource(e.target.value)} />
          <Button className="max-sm:w-full" disabled={!quote || ambiguous} onClick={() => update([...rows.filter(row => row.quote !== quote), { kind, quote, source }])}>
            {kind === 'decision' ? '确认这是我的决定' : selected ? '更新标注' : '添加标注'}
          </Button>
        </div>
      </> : <p className="text-secondary">暂无正文段落。</p>)}
    </>}
  </section>;
}

export function Sections({ sections, active, change }: { sections: string[]; active: string; change: (section: string) => void }) {
  return <div className="flex flex-wrap gap-1" role="group" aria-label="整理视图">
    {sections.map(section => <Button key={section} variant={active === section ? 'secondary' : 'ghost'} aria-pressed={section === active}
      onClick={() => change(section)}>{section}</Button>)}
  </div>;
}

export function KnowledgeDialog({ inbox, storageKey, vaultId, vaultBinding, onClose, onOpen, onChanged }: Props) {
  const scope = useMemo(() => ({ vaultId, vaultBinding }), [vaultId, vaultBinding]);
  const [rows, setRows] = useState<Proposal[]>([]);
  const [data, setData] = useState<Page>();
  const [issue, setIssue] = useState('');
  const [busy, setBusy] = useState(false);
  const [needsReload, setNeedsReload] = useState(false);
  const [selected, select] = useState<string>();
  const [section, setSection] = useState('笔记');
  const [detail, setDetail] = useState('属性与来源');
  const [filter, setFilter] = useState<Field>('mc_kind');
  const [term, setTerm] = useState('');
  const [sort, setSort] = useState('');
  const load = useCallback(async (signal?: AbortSignal) => {
    const notes: KnowledgeNote[] = [];
    let cursor: string | undefined;
    let page: Page;
    do {
      page = await request<Page>('listNotes', { ...scope, includeBody: true, limit: 100, cursor }, signal);
      if (signal?.aborted) return;
      notes.push(...page.notes);
      cursor = page.nextCursor;
    } while (cursor);
    if (inbox) {
      const items: Proposal[] = [];
      do {
        const proposals: {items: Proposal[]; nextCursor?: string} = await request('listProposals', { ...scope, cursor }, signal);
        if (signal?.aborted) return;
        items.push(...proposals.items);
        cursor = proposals.nextCursor;
      } while (cursor);
      setRows(items);
    }
    setData({ notes, coverage: page.coverage });
    setIssue('');
  }, [scope, inbox]);
  useEffect(() => {
    const controller = new AbortController();
    void load(controller.signal).catch(error => { if (!controller.signal.aborted) setIssue(errorMessage(error)); });
    return () => controller.abort();
  }, [load]);
  const run = async (work?: () => Promise<unknown>) => {
    setBusy(true); setIssue('');
    let committed = needsReload;
    try {
      if (work) {
        await work();
        committed = true;
        onChanged();
      }
      await load();
      setNeedsReload(false);
    } catch (error) {
      setNeedsReload(committed);
      setIssue(committed ? '修改已保存，刷新失败。请重新读取最新内容。' : errorMessage(error));
    } finally { setBusy(false); }
  };
  const note = data?.notes.find(n => n.id === selected);
  const save: Save = (name, value, saved) => note && void run(async () => {
    await patch(scope, note, name, value);
    saved?.();
  });
  const visible = useMemo(() => {
    const list = (data?.notes ?? []).filter(n => !term || String(n.fields[filter] ?? '').toLowerCase().includes(term.toLowerCase()));
    return list.sort((a, b) => {
      if (sort) {
        const x = String(a.fields[sort] ?? ''), y = String(b.fields[sort] ?? '');
        if (x !== y) return x && y ? x.localeCompare(y, 'zh') : x ? -1 : 1;
      }
      return b.updatedAt.localeCompare(a.updatedAt);
    });
  }, [data, filter, sort, term]);
  const fieldOptions = Object.entries(knowledgeFields).map(([key, label]) => <Option key={key} value={key}>{label}</Option>);
  return <Dialog open onOpenChange={open => { if (!open && !busy) onClose(); }}>
    <DialogContent className="gap-4 [overflow-wrap:anywhere] sm:max-w-2xl">
      <DialogHeader>
        <DialogTitle>知识整理</DialogTitle>
        <DialogDescription>{note?.relativePath ?? '从已保存的笔记中查找、标注和回顾。'}</DialogDescription>
      </DialogHeader>
      {issue && <div role="alert" className="flex flex-wrap items-center justify-between gap-2 text-error">{issue}
        <Button variant="outline" disabled={busy} onClick={() => void run()}>重新读取</Button>
      </div>}
      {!data && !issue && <p role="status">正在读取当前笔记库…</p>}
      {data && !data.coverage.complete && <p role="status">仍有文件未读取，暂时只显示已读取的内容。</p>}
      {data && <fieldset className="grid min-w-0 grid-cols-1 gap-5" disabled={busy || needsReload} aria-busy={busy}>
        {note ? <>
          <div className="flex min-w-0 flex-wrap items-center gap-2">
            <Button variant="ghost" onClick={() => { select(undefined); setDetail("属性与来源"); }}>返回列表</Button>
            <h2 className="min-w-0 flex-1 truncate text-base font-medium">{noteName(note)}</h2>
            <Button variant="outline" onClick={() => { onClose(); onOpen(note.id); }}>打开原文</Button>
          </div>
          <Sections sections={['属性与来源', '关联', '历史']} active={detail} change={setDetail} />
          {detail === '属性与来源' && <>
            <Properties note={note} key={note.id} save={save} />
            <Attribution note={note} key={note.id + note.contentHash} save={save} />
          </>}
          {detail === '关联' && <Links key={note.id + note.contentHash} note={note} notes={data.notes} scope={scope} run={run} select={select} />}
          {detail === '历史' && <History key={note.id + note.contentHash} note={note} scope={scope} run={run} />}
        </> : <>
          <Sections sections={['笔记', '发现', '维护中心', ...(inbox ? ['助手提案'] : [])]} active={section} change={setSection} />
          {inbox && section === '助手提案' && <ProposalReview rows={rows} notes={data.notes} run={run} scope={scope} select={select} />}
          {section === '发现' && <Discovery notes={data.notes} select={select} />}
          {section === '维护中心' && <Maintenance notes={data.notes} scope={scope} run={run} select={select} storageKey={storageKey} />}
          {section === '笔记' && <>
          <div className="flex flex-wrap gap-2">
            <NativeSelect value={filter} aria-label="筛选属性" onChange={e => setFilter(e.target.value as Field)}>{fieldOptions}</NativeSelect>
            <Input className="min-w-32 flex-1" aria-label="属性值" placeholder="筛选属性值" value={term} onChange={e => setTerm(e.target.value)} />
            <NativeSelect value={sort} aria-label="排序方式" onChange={e => setSort(e.target.value)}>
              <Option value="">最近更新</Option>{fieldOptions}
            </NativeSelect>
          </div>
          <div className="grid max-h-[50dvh] min-w-0 gap-1 overflow-y-auto">
            {!visible.length && <p className="py-6 text-center text-secondary">{data.notes.length ? '没有符合条件的笔记' : '还没有保存的笔记'}</p>}
            {visible.map(row => <Button key={row.id} variant="ghost" className="h-auto min-h-12 justify-start py-2 text-left" onClick={() => select(row.id)}>
              <span className="grid min-w-0 flex-1 gap-1"><span className="truncate">{noteName(row)}</span>
                <span className="truncate text-xs font-normal text-secondary">{row.relativePath}</span></span>
              <span className="max-w-1/3 truncate font-normal text-secondary">{String(row.fields[sort || filter] || '')}</span>
            </Button>)}
          </div>
          </>}
        </>}
      </fieldset>}
      {busy && <p role="status">正在更新…</p>}
    </DialogContent>
  </Dialog>;
}

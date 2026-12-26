import { useState } from 'react';
import type { KnowledgeNote } from '@memocard/contracts/knowledge';
import { request } from '../../src/bridge';
import { noteName, type Run, type Scope } from '../../src/knowledge-actions';
import { Button } from '../components/button';
import { Input } from '../components/input';
import { Checkbox } from '../components/checkbox';
import { NativeSelect, NativeSelectOption as Option } from '../components/native-select';
import { EditReview } from './KnowledgeReview';

export type Proposal = {
  input: { id: string; title: string; kind: 'idea' | 'edit'; reason: string; sample: string; nextStep: string;
    sources: { id: string; baseHash: string }[]; round?: string };
  revision: string; state: string; decision?: string; draftId?: string; projectId?: string; workId?: string;
  condition?: string; revisitAt?: string; ignoredRound?: string;
};

type Props = { notes: KnowledgeNote[]; scope: Scope; row: Proposal; run: Run; select: (id: string) => void };
const states: Record<string, string> = { pending: '待审阅', superseded: '已有新版', dismissed: '已拒绝', completed: '已完成', deferred: '已暂缓', adopted: '已采用' };

function Review({ notes, scope, row, run, select }: Props) {
  const { input } = row;
  const sources = input.sources.map(ref => notes.find(n => n.id === ref.id));
  const first = sources[0];
  const outdated = input.sources.some((ref, i) => sources[i]?.contentHash !== ref.baseHash);
  const [editing, setEditing] = useState(false);
  const [step, setStep] = useState('');
  const [target, setTarget] = useState('');
  const [date, setDate] = useState('');
  const [condition, setCondition] = useState('');
  const [remember, setRemember] = useState(false);
  const [decision, setDecision] = useState('');
  const linked = notes.find(n => n.id === target);
  const review = (action: string, extra: Record<string, unknown> = {}) => request('reviewProposal', {
    ...scope, id: input.id, revision: row.revision, action, confirm: true, ...extra,
  });
  const choose = (action: string) => { setStep(action); setRemember(false); setDecision(''); setTarget(''); };
  const needsLink = step === 'project' || step === 'complete';
  const submit = () => {
    if (step === 'defer') return review(step, { revisitAt: new Date(date + 'T09:00:00').toISOString(), condition });
    return review(step, { ...(needsLink && { targetId: linked?.id, targetHash: linked?.contentHash }),
      ...(remember && { remember: true, decision }) });
  };
  const pending = ['pending', 'deferred'].includes(row.state);
  return <details className="grid min-w-0 gap-2 border-t py-2">
    <summary className="cursor-pointer break-all py-2 font-medium">{input.title} · {row.ignoredRound ? "本轮已忽略" : states[row.state]}</summary>
    <div className="grid min-w-0 gap-3 py-2">
      <p className="text-secondary">{input.reason}</p>
      <div className="flex flex-wrap items-center gap-2">来源
        {sources.map(n => n && <Button className="max-w-full" variant="outline" key={n.id} onClick={() => select(n.id)}>
          <span className="truncate">{noteName(n)}</span>
        </Button>)}
      </div>
      {!editing && <blockquote className="max-h-48 overflow-auto whitespace-pre-wrap border-l-2 pl-3">{input.sample}</blockquote>}
      <p>下一步 · {input.nextStep}</p>
      {outdated && pending && <p role="alert" className="text-error">原文已有新版本，需重新核对后再提交建议。</p>}
      {!step && first && pending && input.kind === 'edit' && !outdated && (editing ?
        <EditReview note={first} initial={input.sample} run={run} submit={body => review('apply', { body })} cancel={() => setEditing(false)} /> :
        <Button variant="outline" onClick={() => setEditing(true)}>审阅差异</Button>)}
      {row.draftId && <p>已生成本机草稿，可从草稿列表继续编辑。</p>}
      {row.condition && row.revisitAt && <p>最早于 {new Date(row.revisitAt).toLocaleDateString()} 重提 · {row.condition}</p>}
      {row.decision && <p className="font-medium">已确认的长期决定 · {row.decision}</p>}
      {[row.projectId, row.workId].map((id, i) => {
        const note = notes.find(n => n.id === id);
        return note && <Button variant="outline" key={i} onClick={() => select(note.id)}>{i ? '完成作品' : '关联项目'} · {noteName(note)}</Button>;
      })}
      {!step && !editing && <div className="flex flex-wrap gap-2">
        {pending && input.kind === 'idea' && !outdated && <>
          <Button onClick={() => choose('draft')}>采用为草稿</Button>
          <Button variant="outline" onClick={() => choose('project')}>关联项目</Button>
        </>}
        {row.state === 'adopted' && <Button onClick={() => choose('complete')}>完成并关联作品</Button>}
        {pending && <>
          <Button variant="outline" onClick={() => choose('defer')}>暂缓</Button>
          {!row.ignoredRound && <Button variant="ghost" onClick={() => void run(() => review('ignore'))}>本轮忽略</Button>}
          <Button variant="ghost" onClick={() => void run(() => review('dismiss'))}>拒绝此建议</Button>
        </>}
      </div>}
      {!!step && <div className="grid min-w-0 gap-3">
        {step === 'defer' ? <>
          <label className="grid gap-2">最早重提日期<Input type="date" value={date} onChange={e => setDate(e.target.value)} /></label>
          <Input aria-label="重提条件" placeholder="满足什么条件再提" value={condition} onChange={e => setCondition(e.target.value)} />
        </> : <>
          {needsLink ? <NativeSelect className="w-full" aria-label="选择关联笔记" value={target} onChange={e => setTarget(e.target.value)}>
            <Option value="">{step === 'project' ? '选择项目笔记' : '选择完成的作品'}</Option>
            {notes.map(n => <Option value={n.id} key={n.id}>{n.relativePath}</Option>)}
          </NativeSelect> : <p>将小样保存到本机草稿，保留助手来源。原笔记不变。</p>}
          {!row.decision && <>
            <label className="flex items-center gap-2"><Checkbox checked={remember} onCheckedChange={setRemember} />允许助手长期记住我写下的决定</label>
            {remember && <Input aria-label="长期决定" value={decision} placeholder="写下你确认的决定" onChange={e => setDecision(e.target.value)} />}
          </>}
        </>}
        <div className="flex flex-wrap justify-end gap-2">
          <Button variant="ghost" onClick={() => choose('')}>取消</Button>
          <Button disabled={(step === 'defer' && (!date || !condition.trim() || new Date(date + 'T09:00:00').getTime() <= Date.now()))
            || (needsLink && !linked) || (remember && !decision.trim())} onClick={() => void run(submit)}>
            {step === 'draft' ? '确认生成草稿' : step === 'defer' ? '确认暂缓' : step === 'project' ? '确认关联项目' : '确认完成'}
          </Button>
        </div>
      </div>}
    </div>
  </details>;
}

export function ProposalReview({ rows, ...context }: Omit<Props, 'row'> & { rows: Proposal[] }) {
  if (!rows.length) return <p className="py-6 text-center text-secondary">当前没有助手提案</p>;
  return <div className="grid min-w-0 gap-2">
    {rows.map(row => <Review key={row.revision} row={row} {...context} />)}
  </div>;
}

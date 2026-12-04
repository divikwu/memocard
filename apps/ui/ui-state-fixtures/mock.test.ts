import { describe,it,expect,vi } from 'vitest';
import { createPreviewMock } from './mock';
import { scenarios,noteId } from './catalog';
import type { DraftList, Environment } from '../src/bridge';
import type { Note, NotePage, NoteProperties, PropertyUpdateResult, VaultStatus } from '@memocard/contracts';

describe('isolated state preview',()=>{
  it('uses the Web environment and the advertised vault capabilities', async () => {
    const local = await createPreviewMock('empty').request('getEnvironment');
    expect(local).toMatchObject({ platform: 'web', storage: 'local-web', capabilities: expect.arrayContaining(['selectVault', 'createVault']) });
    const unsupported = await createPreviewMock('unsupported').request<Environment>('getEnvironment');
    expect(unsupported).toMatchObject({ platform: 'web', storage: 'browser' });
    expect(unsupported.capabilities).not.toContain('createVault');
  });
  it('serves the gallery and range-selection samples from memory', async () => {
    const gallery = createPreviewMock('gallery');
    const { notes } = await gallery.request<{ notes: Note[] }>('queryNotes');
    expect(notes).toHaveLength(12);
    expect((await gallery.request<Note>('getNote', { id: notes[1].id })).title).toBe('让内容成为界面的主角');
    await expect(gallery.request('getNote', { id: 'missing' })).rejects.toMatchObject({ code: 'NOTE_NOT_FOUND' });
    const range = await createPreviewMock('block-range').request<Note>('getNote', { id: noteId });
    expect(range.body.match(/^- \[ \]/gm)).toHaveLength(4);
  });
  it('combines gallery search with exact and descendant tag filters', async () => {
    const gallery = createPreviewMock('gallery');
    const parent = await gallery.request<NotePage>('queryNotes', { query: '留白', tags: ['工作/设计'] });
    expect(parent.notes.map(note => note.title)).toEqual(['让内容成为界面的主角']);
    const exact = await gallery.request<NotePage>('queryNotes', { query: '留白', tags: ['工作/设计'], exactTags: true });
    expect(exact.notes).toEqual([]);
    const multiple = await gallery.request<NotePage>('queryNotes', { tags: ['工作/设计', '生活'] });
    expect(multiple.notes.map(note => note.title)).toEqual(['今天的三件小事']);
    const untagged = await gallery.request<NotePage>('queryNotes', { quickFilters: ['untagged'] });
    expect(untagged.notes.map(note => note.title)).toEqual(['一闪而过的想法', '']);
  });
  it('keeps gallery edits with the selected note and preserves creation order', async () => {
    const gallery = createPreviewMock('gallery');
    const { notes } = await gallery.request<NotePage>('queryNotes');
    const [first, second] = notes;
    const saved = await gallery.request<Note>('saveNote', { id: second.id, baseHash: second.contentHash, body: '更新正文 #设计' });
    expect(saved).toMatchObject({ title: second.title, relativePath: second.relativePath, createdAt: second.createdAt, tags: ['设计'] });
    const updated = await gallery.request<PropertyUpdateResult>('updateNoteProperty', { id: second.id, baseHash: saved.contentHash, name: '摘要', type: 'text', value: '第二条的摘要' });
    expect(updated).toMatchObject({ id: second.id, title: second.title, body: saved.body, propertyData: { contentHash: updated.contentHash } });
    expect((await gallery.request<Note>('getNote', { id: second.id })).contentHash).toBe(updated.contentHash);
    const readProperties = (id: string) => gallery.request<NoteProperties>('getNoteProperties', { id });
    expect((await readProperties(second.id)).properties).toContainEqual(expect.objectContaining({ name: '摘要', value: '第二条的摘要' }));
    expect((await readProperties(first.id)).properties).toContainEqual(expect.objectContaining({ name: '摘要', value: '保留原始内容' }));
    const after = await gallery.request<NotePage>('queryNotes');
    expect(after.notes.map(note => note.id)).toEqual(notes.map(note => note.id));
    expect(after.notes[0]).toEqual(first);
    const added = await gallery.request<Note>('saveNote', { id: 'new-gallery-note', baseHash: null, body: '新笔记' });
    expect(added.title).toBe('');
    expect(notes.some(note => note.relativePath === added.relativePath)).toBe(false);
    const { coverage } = await gallery.request<VaultStatus>('getStatus');
    expect(coverage.indexed).toBe(notes.length + 1);
  });
  it('removes a vault-wide property from each gallery note and future notes', async () => {
    const gallery = createPreviewMock('gallery');
    const [first, second] = (await gallery.request<NotePage>('queryNotes')).notes;
    await gallery.request('updateNoteProperty', { id: first.id, name: '摘要', type: 'text', value: '第一条的摘要' });
    await gallery.request('updateNoteProperty', { id: second.id, name: '摘要', remove: true });
    const added = await gallery.request<Note>('saveNote', { id: 'new-gallery-note', body: '新笔记', baseHash: null });
    for (const item of [first, second, added]) {
      const data = await gallery.request<NoteProperties>('getNoteProperties', { id: item.id });
      expect(data.properties.map(field => field.name)).toEqual(['日期', '阶段']);
      expect(data.contentHash).toBe((await gallery.request<Note>('getNote', { id: item.id })).contentHash);
    }
  });
  it('never delegates mocked operations to a real transport',async()=>{
    const fetch=vi.spyOn(globalThis,'fetch').mockRejectedValue(new Error('real network forbidden'));
    try{
      for(const scenario of scenarios){
        const mock=createPreviewMock(scenario.id);
        for(const operation of ['getStatus','getEnvironment','getDrafts','listTags','listFolders','saveDraft','saveNote','getNoteProperties','updateNoteProperty','selectVault','pickImage','resolveLink','openExternal','openWeb','setMCPEnabled']){
          if(scenario.id === 'property-loading' && operation === 'getNoteProperties')continue;
          await mock.request(operation,{id:noteId,body:'仅模拟',tags:[],name:'摘要',value:'仅模拟'}).catch(()=>undefined);
        }
      }
      expect(fetch).not.toHaveBeenCalled();
    }finally{fetch.mockRestore();}
  });
  it('keeps edits, new copies and reminder changes in their own instance',async()=>{
    const first=createPreviewMock('draft-single'),second=createPreviewMock('draft-single');
    const before=second.snapshot();
    const list=await first.request<DraftList>('getDrafts');
    await first.request('dismissDraftReminder',{draftKey:list.unscopedDrafts![0].draftKey});
    await first.request('saveDraft',{id:noteId,body:'仅内存',tags:[],baseHash:null});
    await first.request('saveNote',{id:'preview-copy',body:'仅副本'});
    expect(first.snapshot().drafts[0].reminderDismissed).toBe(true);
    expect(first.snapshot().notes[0].body).toBe('仅副本');
    expect(second.snapshot()).toEqual(before);
    expect(createPreviewMock('draft-single').snapshot()).toEqual(before);
  });
  it('preserves failed edits and lets retry succeed',async()=>{
    const mock=createPreviewMock('save-error');
    const pending={id:noteId,body:'未保存修改',tags:[],baseHash:'preview-hash'};
    await mock.request('saveDraft',pending);
    await expect(mock.request('saveNote',pending)).rejects.toMatchObject({code:'IO_ERROR'});
    expect(mock.snapshot().drafts.some(draft=>draft.body === pending.body)).toBe(true);
    mock.retry();
    expect((await mock.request<Note>('saveNote',pending)).body).toBe(pending.body);
  });
  it('blocks lossy conversion without changing properties',async()=>{
    const mock=createPreviewMock('lossy-conversion'),before=mock.snapshot();
    await expect(mock.request('updateNoteProperty',{id:noteId,name:'摘要',type:'checkbox',definition:true})).rejects.toMatchObject({code:'LOSSY_PROPERTY_CONVERSION'});
    expect(mock.snapshot()).toEqual(before);
  });
  it('models multiple versions, unreadable drafts and permissions separately',async()=>{
    const versions=await createPreviewMock('draft-versions').request<DraftList>('getDrafts');
    expect(versions.drafts).toHaveLength(2);
    expect(versions.drafts[0].id).toBe(versions.drafts[1].id);
    expect(versions.drafts[0].pendingProperties).not.toEqual(versions.drafts[1].pendingProperties);
    const corrupt=await createPreviewMock('draft-corrupt').request<DraftList>('getDrafts');
    expect(corrupt.issues).toHaveLength(1);expect(corrupt.unscopedDrafts).toHaveLength(1);
    const mock=createPreviewMock('permission');
    expect((await mock.request<VaultStatus>('getStatus')).connected).toBe(false);
    await mock.request('reauthorizeVault');
    expect((await mock.request<VaultStatus>('getStatus')).connected).toBe(true);
  });
  it('denies unknown operations instead of falling back to native APIs',async()=>{
    const mock=createPreviewMock('empty');
    for(const operation of ['openExternal','openWeb','deleteNote','importAttachment'])await expect(mock.request(operation)).rejects.toMatchObject({code:'PREVIEW_ONLY'});
  });
});

it('updates tag ancestors and counts after saving and replacing an inline child tag', async () => {
  const mock = createPreviewMock('loading');
  const initial = await mock.request<Note>('getNote', {id:noteId});
  await mock.request('saveNote', {...initial,body:'记录 #验收/测绘 #验收',tags:['验收/测绘','验收']});
  const list = await mock.request<{tags:{name:string;count:number}[]}>('listTags');
  expect(list.tags.find(tag => tag.name === '验收/测绘')).toEqual({name:'验收/测绘',count:1});
  expect(list.tags.find(tag => tag.name === '验收')?.count).toBe(6);
  await mock.request('saveNote', {...initial,body:'记录 #验收/设计',tags:['验收/设计']});
  const updated = await mock.request<{tags:{name:string;count:number}[]}>('listTags');
  expect(updated.tags.some(tag => tag.name === '验收/测绘')).toBe(false);
  expect(updated.tags).toContainEqual({name:'验收/设计',count:1});
});

it('indexes property child tags and preserves them through a later body save', async () => {
  const mock = createPreviewMock('loading');
  const initial = await mock.request<Note>('getNote', {id:noteId});
  const saved = await mock.request<Note>('updateNoteProperty', {id:noteId,baseHash:initial.contentHash,name:'tags',type:'list',value:['验收/测绘']});
  expect(saved.body).toBe(initial.body);
  expect((await mock.request<{tags:{name:string;count:number}[]}>('listTags')).tags).toContainEqual({name:'验收/测绘',count:1});
  await mock.request('saveNote', {...saved,body:'修改正文 #验收',tags:['验收']});
  expect((await mock.request<{tags:{name:string;count:number}[]}>('listTags')).tags).toContainEqual({name:'验收/测绘',count:1});
});

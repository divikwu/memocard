/* global window, navigator, fetch, crypto */
import console from 'node:console';
import { randomUUID } from 'node:crypto';
import { chromium } from 'playwright';
import { preview } from 'vite';
import { fileURLToPath, URL } from 'node:url';
import { join } from 'node:path';
import { writeFile, readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';

export async function verifyKnowledgeWeb({ f, call, output }) {
  const root = fileURLToPath(new URL('../', import.meta.url));
  const files = {
    '渡口札记.md': '---\nforeign: {proof: 1} # keep\n---\n清晨去码头观察客流。\n轮渡也许更方便。\n先在南岸试行。 #观察',
    '出行方案.md': '旧的研究材料，记录交通方式。\n[[渡口札记]]',
  };
  for (const [file, value] of Object.entries(files)) await writeFile(join(f.root, 'Vault A', file), value);
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  const listed = await call('list_notes');
  const target = listed.notes.find(note => note.relativePath === '出行方案.md');
  const edit = { id: randomUUID(), kind: 'edit', title: '补充出行样本', sample: files['出行方案.md'] + '\n补充地铁样本',
    reason: '补充对比维度', nextStep: '逐段核对', binding: listed.binding, sources: [{ id: target.id, baseHash: target.contentHash }] };
  await call('submit_proposal', edit);
  await call('submit_proposal', { ...edit, id: randomUUID(), title: '另一种出行样本' });
  const seed = listed.notes.find(note => note.id !== target.id);
  const submitIdea = async title => call('submit_proposal', {
    id: randomUUID(), binding: listed.binding, kind: 'idea', round: 'week-one', title,
    reason: '从虚构观察中提炼一个写作方向', sample: '清晨的渡口还没有第一班船。', nextStep: '整理乘客访谈',
    sources: [{ id: seed.id, baseHash: seed.contentHash }],
  });
  const web = (await f.host.command('web-launch')).data.url;
  const server = await preview({ root, configFile: false, preview: { host: '127.0.0.1', port: 0, open: false } });
  const browser = await chromium.launch();
  try {
    for (const mode of ['http', 'folder']) {
      const page = await browser.newPage({ viewport: { width: 1220, height: 816 } });
      page.setDefaultTimeout(12000);
      const errors = [];
      page.on('pageerror', error => errors.push(String(error)));
      const shot = name => page.screenshot({ path: join(output, mode + '-' + name + '.png') });
      try {
        if (mode === 'folder') {
          // Substitute the OS picker only. Exercise Chromium's actual isolated
          // FileSystemDirectoryHandle, writable streams, locks and IndexedDB.
          await page.addInitScript(seed => {
            window.showDirectoryPicker = async () => {
              const handle = await (await navigator.storage.getDirectory()).getDirectoryHandle('测试', { create: true });
              for (const [name, value] of Object.entries(seed)) {
                const stream = await (await handle.getFileHandle(name, { create: true })).createWritable();
                await stream.write(value); await stream.close();
              }
              return handle;
            };
          }, files);
          await page.goto(server.resolvedUrls.local[0]);
          await page.getByRole('button', { name: '打开已有笔记库' }).first().click();
        } else await page.goto(web);
        const button = name => page.getByRole('button', { name, exact: true });
        const dialog = page.getByRole('dialog');
        // A lazy overlay must never become a new row in the workspace grid.
        const gate = Promise.withResolvers();
        const feature = '**/assets/KnowledgeDialog-*.js';
        await page.route(feature, async route => {
          await gate.promise;
          await route.continue();
        }, { times: 1 });
        try {
          await button('知识整理').waitFor();
          const shell = page.locator('.web-app-shell');
          const bounds = await shell.boundingBox();
          await button('知识整理').click();
          await page.getByText('正在打开知识整理…', { exact: true }).waitFor();
          assert.deepEqual(await shell.boundingBox(), bounds);
        } finally {
          gate.resolve();
        }
        await dialog.getByText('渡口札记', { exact: true }).click();
        await dialog.getByLabel('类型', { exact: true }).fill('田野记录');
        await button('保存属性').click();
        await dialog.getByText('田野记录', { exact: true }).waitFor();
        if (mode === 'http') {
          const path = join(f.root, 'Vault A', '渡口札记.md');
          const kind = dialog.getByLabel('类型', { exact: true });
          await kind.fill('本机草案');
          const other = (await readFile(path, 'utf8')).replace('田野记录', '外部更新');
          await writeFile(path, other);
          await button('保存属性').click();
          await button('重新读取').click();
          await dialog.getByText('外部更新', { exact: true }).waitFor();
          assert.equal(await kind.inputValue(), '本机草案');
          await shot('property-conflict');
          assert.ok(await button('保存属性').isDisabled());
          assert.equal(await readFile(path, 'utf8'), other);
          await button('使用当前值').click();
          assert.equal(await kind.inputValue(), '外部更新');
          await kind.fill('田野记录');
          await writeFile(path, other.replace('外部更新', '二次外部更新'));
          await button('保存属性').click();
          await button('重新读取').click();
          await button('保留我的修改').click();
          assert.equal(await kind.inputValue(), '田野记录');
          assert.ok(await button('保存属性').isEnabled());
          assert.match(await readFile(path, 'utf8'), /二次外部更新/);
          const failRefresh = async route => {
            if (route.request().postDataJSON().operation !== 'listNotes') return route.continue();
            return route.fulfill({ status: 503, json: { ok: false } });
          };
          await page.route('**/api/bridge', failRefresh);
          await button('保存属性').click();
          await dialog.getByText(/修改已保存，刷新失败/).waitFor();
          assert.ok(await button('保存属性').isDisabled());
          assert.match(await readFile(path, 'utf8'), /田野记录/);
          await shot('refresh-failure');
          await page.unroute('**/api/bridge', failRefresh);
          await button('重新读取').click();
          await dialog.getByText('田野记录', { exact: true }).waitFor();
        }
        await dialog.getByLabel('选择属性').selectOption('mc_review');
        await dialog.getByLabel('回顾日期', { exact: true }).fill('2020-01-10');
        await button('保存属性').click();
        await dialog.getByText('2020-01-10', { exact: true }).waitFor();
        await dialog.getByLabel('原文段落').selectOption('轮渡也许更方便。');
        await dialog.getByLabel('内容归属').selectOption('example');
        await dialog.getByLabel('原始出处').fill('模拟助手 A');
        await button('添加标注').click();
        await button('移除标注').waitFor();
        await shot('attribution');
        await button('返回列表').click();
        await dialog.getByLabel('属性值').fill('田野');
        assert.equal(await dialog.getByText('出行方案', { exact: true }).count(), 0);
        await dialog.getByLabel('属性值').fill('');
        await dialog.getByLabel('排序方式').selectOption('mc_review');
        assert.equal(await dialog.getByRole('button', { name: /\.md/ }).first().innerText().then(text => text.includes('渡口札记')), true);
        await dialog.getByLabel('排序方式').selectOption('');
        const source = mode === 'http' ? await readFile(join(f.root, 'Vault A/渡口札记.md'), 'utf8') : await page.evaluate(async () => {
          const folder = await (await navigator.storage.getDirectory()).getDirectoryHandle('测试');
          return (await (await folder.getFileHandle('渡口札记.md')).getFile()).text();
        });
        assert.match(source, /foreign: \{proof: 1\} # keep/);
        assert.match(source, /mc_origins/);
        assert.ok(source.endsWith('先在南岸试行。 #观察'));
        if (mode === 'http') {
          const listed = await call('list_notes', { fields: { mc_kind: '田野记录' } });
          const { notes } = await call('get_notes', { ids: [listed.notes[0].id] });
          assert.equal(notes[0].origins.passages[0].confirmedDecision, false);
        }
        await dialog.getByText('渡口札记', { exact: true }).click();
        await button('关联').click();
        await dialog.getByText('入链 · 1').waitFor();
        await dialog.getByLabel('目标笔记').selectOption({ label: '出行方案.md' });
        await dialog.getByLabel('关联类型').selectOption('支持');
        await button('预览关联').click();
        await shot('review');
        await button('确认修改').click();
        await dialog.getByText('出链 · 1').waitFor();
        await button('历史').click();
        await dialog.getByRole('button', { name: /本机编辑/ }).first().click();
        await button('确认恢复此版本').waitFor();
        await shot('history');
        await button('确认恢复此版本').click();
        await dialog.getByRole('button', { name: /恢复版本/ }).first().waitFor();
        await button('返回列表').click();
        await button('发现').click();
        const model = Promise.withResolvers();
        const query = dialog.getByLabel('查找相关材料');
        await page.route('**/assets/local-embeddings-*.js', async route => {
          await model.promise;
          await route.continue();
        }, { times: 1 });
        try {
          await query.fill('渡船');
          await button('查找相关').click();
          await dialog.getByText('正在本机查找…').waitFor();
          await query.fill('已改查询条件');
        } finally { model.resolve(); }
        await dialog.getByText('正在本机查找…').waitFor({ state: 'hidden' });
        assert.equal(await dialog.getByText(/本地语义相近/).count(), 0);
        await query.fill('渡船');
        await button('查找相关').click();
        await dialog.getByText(/本地语义相近/).waitFor();
        await shot('discovery');
        await dialog.getByLabel('查找相关材料').fill('no-such-zqx');
        await button('查找相关').click();
        await dialog.getByText('没有找到相关笔记').waitFor();
        await dialog.getByText(/没有可用词向量/).waitFor();
        await button('维护中心').click();
        await dialog.getByLabel('维护类别').selectOption('待整理');
        await button('推迟一天').first().click();
        await dialog.getByText('当前没有待核对的建议').waitFor();
        await dialog.getByLabel('维护类别').selectOption('值得重看');
        await button('审阅修改').click();
        const reviewed = dialog.getByLabel('修改草案');
        await reviewed.fill(await reviewed.inputValue() + '\n已核实访谈日期。');
        await shot('maintenance');
        await button('确认修改').click();
        // Wait for the newly saved version to replace the previous details
        // element before expanding it. The editor can close ahead of reload.
        const savedDetails = dialog.locator('details').filter({ hasText: '已核实访谈日期。' });
        await savedDetails.waitFor({ state: 'attached' });
        await dialog.locator('fieldset[aria-busy="false"]').waitFor();
        await button('审阅修改').waitFor();
        await savedDetails.getByText('渡口札记.md', { exact: true }).click();
        await savedDetails.getByText(/已核实访谈日期。/).waitFor();
        await button('忽略此版本').click();
        await dialog.getByText('当前没有待核对的建议').waitFor();
        if (mode === 'http') {
          await button('助手提案').click();
          await dialog.getByText('补充出行样本 · 待审阅').click();
          await button('审阅差异').click();
          await button('取消修改').click();
          assert.equal((await call('get_note', { id: target.id })).contentHash, target.contentHash);
          await button('审阅差异').click();
          await shot('assistant-edit');
          await button('确认修改').click();
          await dialog.getByText('补充出行样本 · 已完成').waitFor();
          await dialog.getByText('另一种出行样本 · 待审阅').click();
          await dialog.getByText(/原文已有新版本/).waitFor();
          await shot('conflict');
          assert.equal((await call('get_note', { id: target.id })).body, edit.sample);
          assert.equal((await call('list_history', { id: target.id })).versions[0].source, 'assistant');
          assert.equal((await call('get_links', { id: target.id })).outgoing.length, 1);
          // Fresh proposals are bound to the latest version after the review above.
          seed.contentHash = (await call('get_note', { id: seed.id })).contentHash;
          const accepted = await submitIdea('写一篇渡口观察');
          const deferred = await submitIdea('另约一次访谈');
          const ignored = await submitIdea('这周的随笔');
          const project = await submitIdea('加入已有课题');
          await page.keyboard.press('Escape');
          await button('知识整理').click();
          await button('助手提案').click();
          const expand = async title => dialog.getByText(title, { exact: true }).click();
          await expand('写一篇渡口观察 · 待审阅');
          await button('采用为草稿').click();
          await button('取消').click();
          await button('采用为草稿').click();
          await dialog.getByText('允许助手长期记住我写下的决定').click();
          await dialog.getByLabel('长期决定').fill('此题保留访谈原话');
          await shot('idea');
          await button('确认生成草稿').click();
          await expand('写一篇渡口观察 · 已采用');
          await dialog.getByText(/已生成本机草稿/).waitFor();
          await button('完成并关联作品').click();
          await dialog.getByLabel('选择关联笔记').selectOption(target.id);
          await button('确认完成').click();
          await dialog.getByText('写一篇渡口观察 · 已完成').waitFor();
          await expand('加入已有课题 · 待审阅');
          await button('关联项目').click();
          await dialog.getByLabel('选择关联笔记').selectOption(target.id);
          await button('确认关联项目').click();
          await dialog.getByText('加入已有课题 · 已采用').waitFor();
          await expand('另约一次访谈 · 待审阅');
          await button('暂缓').click();
          await dialog.getByLabel('最早重提日期').fill('2099-01-01');
          await dialog.getByLabel('重提条件').fill('补齐第二份样本');
          await button('确认暂缓').click();
          await dialog.getByText('另约一次访谈 · 已暂缓').waitFor();
          await expand('这周的随笔 · 待审阅');
          await button('本轮忽略').click();
          await dialog.getByText('这周的随笔 · 本轮已忽略').waitFor();
          const same = await call('list_proposals', { round: 'week-one' });
          assert.ok(!same.items.some(row => row.input.id === ignored.input.id));
          const next = (await call('list_proposals', { round: 'week-two' })).items;
          const feedback = row => next.find(item => item.input.id === row.input.id);
          assert.equal(feedback(deferred).condition, '补齐第二份样本');
          assert.equal(feedback(deferred).decision, undefined);
          assert.equal(feedback(ignored).state, 'pending');
          assert.equal(feedback(ignored).decision, undefined);
          assert.equal(feedback(project).projectId, target.id);
          assert.equal(feedback(project).decision, undefined);
          assert.equal(feedback(accepted).workId, target.id);
          assert.equal(feedback(accepted).decision, '此题保留访谈原话');
          const drafts = await page.evaluate(async () => {
            const response = await fetch('/api/bridge', { method: 'POST', headers: { 'Content-Type': 'application/json' },
              body: JSON.stringify({ version: 1, requestId: crypto.randomUUID(), operation: 'getDrafts', params: {} }) });
            return (await response.json()).data.drafts;
          });
          const draft = drafts.find(d => d.id === feedback(accepted).draftId);
          assert.ok(draft.body.includes('助手提案小样') && draft.body.includes(accepted.input.sample));
          assert.equal((await call('get_note', { id: seed.id })).contentHash, seed.contentHash);
          await shot('feedback');
        }
        await page.keyboard.press('Escape');
        await page.setViewportSize({ width: 390, height: 844 });
        await button('页面操作').click();
        await page.getByText('知识整理', { exact: true }).click();
        await dialog.getByText('渡口札记', { exact: true }).click();
        await button('移除标注').waitFor();
        assert.ok(await dialog.evaluate(el => el.scrollWidth <= el.clientWidth + 1));
        await shot('mobile');
        await page.keyboard.press('Escape');
        const imported = ['旧记录.md', '---\n2024: legacy\n---\n未迁移的旧文件'];
        const longTitle = 'long-title-'.repeat(14);
        const extra = [imported, [longTitle + '.md', '---\nmc_kind: {legacy: true}\nmc_origins: [future]\n---\n旧版来源']];
        if (mode === 'http') {
          for (const [file, content] of extra) await writeFile(join(f.root, 'Vault A', file), content);
        } else await page.evaluate(async entries => {
          const folder = await (await navigator.storage.getDirectory()).getDirectoryHandle('测试');
          for (const [name, content] of entries) {
            const writer = await (await folder.getFileHandle(name, { create: true })).createWritable();
            await writer.write(content); await writer.close();
          }
        }, extra);
        await button('页面操作').click();
        await page.getByText('知识整理', { exact: true }).click();
        await dialog.getByText('旧记录', { exact: true }).click();
        await dialog.getByText(/原文件使用特殊 YAML/).waitFor();
        assert.ok(await button('保存属性').isDisabled());
        assert.equal(await dialog.getByLabel('原文段落').count(), 0);
        await shot('legacy');
        await button('返回列表').click();
        await dialog.getByText(longTitle, { exact: true }).click();
        await dialog.getByText(/已有同名属性的类型不同/).waitFor();
        await dialog.getByText(/已有标注无法解析/).waitFor();
        assert.ok(await button('保存属性').isDisabled());
        const dimensions = await dialog.evaluate(el => {
          const outside = [...el.querySelectorAll('*')].filter(n => n.getBoundingClientRect().right > el.getBoundingClientRect().right + 1)
            .map(n => [n.tagName, n.className, n.clientWidth]).slice(0, 8);
          return { width: el.clientWidth, content: el.scrollWidth, outside };
        });
        console.info(mode, 'long title', dimensions);
        assert.ok(dimensions.content <= dimensions.width + 1);
        assert.deepEqual(dimensions.outside, []);
        await shot('long-name');
        if (mode === 'http') {
          await page.keyboard.press('Escape');
          await writeFile(join(f.root, 'Vault A', '暂不可读.md'), Uint8Array.of(255, 254));
          const partial = await call('list_changes');
          assert.equal(partial.coverage.complete, false);
          assert.equal(partial.checkpoint, null);
          assert.deepEqual(partial.changes, []);
          await button('页面操作').click();
          await page.getByText('知识整理', { exact: true }).click();
          await dialog.getByText(/仍有文件未读取/).waitFor();
          await dialog.getByText('渡口札记', { exact: true }).waitFor();
          await shot('incomplete');
        }
        assert.deepEqual(errors, []);
      } catch (error) {
        await shot('failure');
        console.error((await page.locator('body').innerText()).slice(-550), errors);
        throw error;
      } finally { await page.close(); }
    }
  } finally { await browser.close(); await server.close(); }
}

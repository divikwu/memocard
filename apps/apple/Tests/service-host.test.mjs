import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { promisify } from 'node:util';
import { mkdtemp, readFile, rm, mkdir, writeFile, copyFile, stat, appendFile, rename } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createInterface } from 'node:readline';
import { createHash, randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import { requestNativeWithBinding } from '../../mcp/src/native-client.ts';

const requireMCP = createRequire(new URL('../../mcp/package.json', import.meta.url));
const { Client } = requireMCP('@modelcontextprotocol/sdk/client/index.js');
const { StdioClientTransport } = requireMCP('@modelcontextprotocol/sdk/client/stdio.js');
const repository = fileURLToPath(new URL('../../../', import.meta.url));
let buildDirectory;
let executable;
before(async () => {
  assert.equal(process.platform, 'darwin');
  buildDirectory = await mkdtemp(join(tmpdir(), 'memocard-service-host-build-'));
  const sources = join(buildDirectory, 'Sources/ServiceHostHarness');
  await mkdir(sources, { recursive: true });
  for (const source of ['Service/ServiceHost.swift', 'Service/ServiceMCPServer.swift', 'Service/ServiceMCPVaults.swift',
    'Sources/LocalReadServer.swift', 'Sources/MCPAuthorization.swift', 'Tests/ServiceHostHarness.swift']) {
    await copyFile(new URL('../' + source, import.meta.url), join(sources, source.split('/').at(-1)));
  }
  // Expose the real dispatch only in the isolated harness; production visibility stays private.
  await appendFile(join(sources, 'ServiceHost.swift'), `
extension ServiceHost {
  func regressionWebStatus() async throws -> [String: Any] {
    guard let vaultURL else { throw fault("BAD_FIXTURE", "No test vault") }
    try await store.open(url: vaultURL, create: false, binding: vaultGeneration)
    return await webRequest(["version": 1, "requestId": "regression", "operation": "getStatus",
      "params": ["background": true], "_authorizationEpoch": webAuthorizationEpoch])
  }
  func regressionWebLaunch() async throws -> URL { try await launchURL() }
  func regressionOpenFolder(_ folder: URL) async throws {
    _ = try await switchVault(to: folder, bookmark: authorize(folder), create: false, reconnect: false)
  }
  func regressionRestoreMCP() async { await restoreMCP() }
}
`);
  await writeFile(join(buildDirectory, 'Package.swift'), `// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "ServiceHostRegression", platforms: [.macOS(.v14)], dependencies: [
  .package(path: ${JSON.stringify(join(repository, 'packages/native-core'))}),
  .package(path: ${JSON.stringify(join(repository, 'packages/local-service'))}),
], targets: [.executableTarget(name: "ServiceHostHarness", dependencies: [
  .product(name: "MemoCardCore", package: "native-core"),
  .product(name: "MemoCardLocalWeb", package: "local-service"),
])], swiftLanguageVersions: [.v5])
`);
  const scratch = join(repository, 'build/service-host-tests');
  await promisify(execFile)('swift', ['build', '--package-path', buildDirectory, '--scratch-path', scratch],
    { timeout: 180_000, maxBuffer: 4 * 1024 * 1024 });
  executable = join(scratch, 'debug/ServiceHostHarness');
});
after(async () => { if (buildDirectory) await rm(buildDirectory, { recursive: true, force: true }); });

async function launch(root) {
  const child = spawn(executable, [root], { stdio: ['pipe', 'pipe', 'pipe'] });
  const events = []; const waiters = [];
  let stderr = ''; let sequence = 0;
  child.stderr.on('data', bytes => { stderr += bytes; });
  const lines = createInterface({ input: child.stdout });
  lines.on('line', line => {
    const value = JSON.parse(line);
    const index = waiters.findIndex(waiter => waiter.matches(value));
    if (index < 0) events.push(value); else waiters.splice(index, 1)[0].resolve(value);
  });
  const wait = (event, requestID) => {
    const matches = value => value.event === event && (requestID === undefined || value.requestID === requestID);
    const index = events.findIndex(matches);
    if (index >= 0) return Promise.resolve(events.splice(index, 1)[0]);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`Host event timeout: ${event}; ${stderr}`)), 10_000);
      waiters.push({ matches, resolve: value => { clearTimeout(timer); resolve(value); } });
    });
  };
  const host = { child, wait,
    async command(action, args = {}) {
      const requestID = String(++sequence); const pending = wait('done', requestID);
      child.stdin.write(JSON.stringify({ action, requestID, ...args }) + '\n'); return pending;
    },
    async stop() {
      if (child.exitCode === null) {
        const exit = new Promise(resolve => child.once('exit', resolve));
        child.stdin.end(); const timeout = setTimeout(() => child.kill('SIGTERM'), 2000);
        await exit; clearTimeout(timeout);
        assert.equal(child.exitCode, 0, stderr);
      }
      lines.close();
      assert.equal(stderr, '', 'Host must not log vault content or credentials');
    },
  };
  host.ready = await wait('ready');
  return host;
}

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'memocard-service-host-'));
  const path = join(root, 'config/service-connection.json');
  let current = await launch(root);
  t.after(async () => { await current.command('cleanup'); await current.stop(); await rm(root, { recursive: true, force: true }); });
  return { root, path, get host() { return current; },
    config: () => readFile(path, 'utf8').then(JSON.parse),
    call: (operation, params = {}) => requestNativeWithBinding(path, operation, params),
    async restart() { await current.stop(); current = await launch(root); return current.ready; },
  };
}

async function webSession(launchUrl) {
  const url = new URL(launchUrl);
  const token = new URLSearchParams(url.hash.split('?')[1]).get('token');
  const post = (path, body, cookie) => fetch(url.origin + path, {
    method: 'POST', body: JSON.stringify(body),
    headers: { Origin: url.origin, 'Content-Type': 'application/json', ...(cookie ? { Cookie: cookie } : {}) },
  });
  const session = await post('/api/session', { token });
  assert.equal(session.status, 200);
  const cookie = session.headers.get('set-cookie').split(';')[0];
  return (operation, params = {}) => post('/api/bridge', { version: 1, requestId: randomUUID(), operation, params }, cookie);
}

test('local Web reads original photo metadata only for the authorized vault', async t => {
  const f = await fixture(t);
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const { vaultBinding } = (await (await request('getEnvironment')).json()).data;
  const path = 'assets/photo.jpg';
  await mkdir(join(f.root, 'Vault A/assets'), { recursive: true });
  await copyFile(join(repository, 'tests/fixtures/images/info.jpg'), join(f.root, 'Vault A', path));
  const info = await (await request('getPhotoInfo', { path, vaultBinding })).json();
  assert.ok(info.ok, JSON.stringify(info.error));
  assert.equal(info.data.model, 'RICOH GR IIIx HDF');
  assert.equal(info.data.width, 96);
  assert.equal(info.data.equivalent, 40);
  assert.equal(info.data.lens, undefined);
  const hash = value => createHash('sha256').update(value).digest('hex');
  const record = join(f.root, 'Vault A/.memocard', 'photo-info-' + hash(path) + '.json');
  const digest = hash(await readFile(join(f.root, 'Vault A', path)));
  const location = { path, vaultBinding, latitude: 0, longitude: -2.5 };
  await f.host.command('mock-photo-place', { place: '示例市 · 湖畔公园' });
  for (const operation of ['getPhotoMap', 'getPhotoPlace', 'openPhotoMap']) {
    assert.equal((await (await request(operation, location)).json()).error.code, 'INVALID_ARGUMENT');
    assert.equal((await (await request(operation, { ...location, vaultBinding: randomUUID() })).json()).error.code, 'UNAUTHORIZED');
  }
  await writeFile(record, JSON.stringify({ version: 1, digest, fields: {
    iso: 42, lens: 'Recovered', originalFilename: 'R0009313.JPG', latitude: 0, longitude: -2.5,
  } }));
  const recovered = (await (await request('getPhotoInfo', { path, vaultBinding })).json()).data;
  assert.equal(recovered.lens, 'Recovered');
  assert.equal(recovered.iso, 250);
  assert.equal(recovered.originalFilename, 'R0009313.JPG');
  assert.ok(recovered.supplementHash);
  const before = await readFile(record);
  assert.deepEqual((await (await request('getPhotoPlace', location)).json()).data, { place: '示例市 · 湖畔公园' });
  assert.deepEqual(await readFile(record), before);
  assert.equal((await (await request('getPhotoInfo', { path, vaultBinding })).json()).data.place, undefined);
  assert.ok((await (await request('openPhotoMap', location)).json()).ok);
  for (const operation of ['getPhotoMap', 'getPhotoPlace', 'openPhotoMap']) {
    assert.equal((await (await request(operation, { ...location, latitude: 1 })).json()).error.code, 'INVALID_ARGUMENT');
  }
  assert.equal((await f.host.command('mock-photo-place')).data.lookups, 1);
  assert.deepEqual((await (await request('getPhotoPlace', location)).json()).data, {});
  const named = JSON.parse(before);
  named.fields.place = '原有地名';
  await writeFile(record, JSON.stringify(named));
  assert.deepEqual((await (await request('getPhotoPlace', location)).json()).data, { place: '原有地名' });
  assert.equal((await f.host.command('mock-photo-place')).data.lookups, 2);
  await rm(record);
  assert.equal((await (await request('getPhotoPlace', location)).json()).error.code, 'INVALID_ARGUMENT');
  assert.equal((await (await request('openPhotoMap', location)).json()).error.code, 'INVALID_ARGUMENT');
  assert.equal((await (await request('getPhotoInfo', { path, vaultBinding })).json()).data.lens, undefined);
  assert.equal((await (await request('getPhotoInfo', { path, vaultBinding: randomUUID() })).json()).error.code, 'UNAUTHORIZED');
});

test('local Web saves creation time through the shared native store', async t => {
  const f = await fixture(t);
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const status = await (await request('getStatus')).json();
  assert.ok(status.data.capabilities.includes('setNoteCreatedAt'));
  const id = randomUUID().toLowerCase();
  const note = await (await request('saveNote',{id,title:'Web date',body:'Keep this note',tags:[],baseHash:null})).json();
  assert.ok(note.ok,JSON.stringify(note.error));
  const params = {id,baseHash:note.data.contentHash,createdAt:'2024-02-29T01:30:00+08:00'};
  const updated = await (await request('setNoteCreatedAt',params)).json();
  assert.ok(updated.ok,JSON.stringify(updated.error));
  assert.equal(updated.data.createdAt,'2024-02-28T17:30:00.000Z');
  assert.equal(updated.data.propertyData.contentHash,updated.data.contentHash);
  const stale = await (await request('setNoteCreatedAt',params)).json();
  assert.equal(stale.error.code,'HASH_CONFLICT');
  await f.restart();
  const reopened = await webSession((await f.host.command('web-launch')).data.url);
  const read = await (await reopened('getNote',{id})).json();
  assert.equal(read.data.createdAt,updated.data.createdAt);
  assert.equal(read.data.body,'Keep this note');
});

test('note links open through the active vault session and expire when that vault changes', async t => {
  const f = await fixture(t);
  const status = await f.call('getStatus');
  const id = randomUUID();
  const link = `memocard://note/${id}?vault=${status.binding.vaultId}`;

  const malformed = await f.host.command('note-launch', { url: link + '&url=https://example.com' });
  assert.equal(malformed.data, undefined);
  assert.equal(malformed.error, undefined);
  const wrongVault = await f.host.command('note-launch', { url: `memocard://note/${id}?vault=${randomUUID()}` });
  assert.equal(wrongVault.error, 'VAULT_CHANGED');

  const launch = await f.host.command('note-launch', { url: link });
  assert.equal(launch.error, undefined, launch.message);
  const url = new URL(launch.data.url);
  const launchParams = new URLSearchParams(url.hash.split('?')[1]);
  assert.equal(url.hostname, '127.0.0.1');
  assert.equal(launchParams.get('note'), id);
  const request = await webSession(url);
  assert.equal((await (await request('getStatus')).json()).data.vaultId, status.binding.vaultId);

  const unused = await f.host.command('note-launch', { url: link });
  assert.equal((await f.host.command('switch', { name: 'Vault B' })).error, undefined);
  await assert.rejects(webSession(unused.data.url), { actual: 401 });
  assert.equal((await f.host.command('note-launch', { url: link })).error, 'VAULT_CHANGED');
});

test('renaming a registered vault refreshes its bookmark and survives restart', async t => {
  const f = await fixture(t);
  await rename(join(f.root, 'Vault B'), join(f.root, 'Vault B renamed'));
  const selected = await f.host.command('switch', { name: 'Vault B' });
  assert.equal(selected.error, undefined, selected.message);
  assert.equal(selected.vaultName, 'Vault B renamed');
  assert.equal((await f.restart()).vaultName, 'Vault B renamed');
  await f.host.command('switch', { name: 'Vault A' });
  assert.equal((await f.host.command('switch', { name: 'Vault B renamed' })).vaultName, 'Vault B renamed');
});

test('a missing registered folder gives the reason and recovery steps in the menu and Web', async t => {
  const f = await fixture(t);
  const before = (await f.call('getStatus')).binding;
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const { data: { vaults } } = await (await request('listVaults')).json();
  const vaultId = vaults.find(v => v.name === 'Vault B').vaultId;
  await rm(join(f.root, 'Vault B'), { recursive: true });
  const menu = await f.host.command('switch', { name: 'Vault B' });
  assert.equal(menu.error, 'NOT_FOUND');
  assert.match(menu.message, /找不到.*Vault B.*原先授权的文件夹.*重新选择/);
  assert.equal(menu.vaultName, 'Vault A');
  const web = await (await request('activateVault', { vaultId })).json();
  assert.equal(web.ok, false);
  assert.equal(web.error.message, menu.message);
  assert.equal((await (await request('getStatus', { background: true })).json()).data.vaultName, 'Vault A');
  assert.deepEqual((await f.call('getStatus')).binding, before);
});

test('removeVaultRecord forgets an inactive folder without writing files, switching Web or changing MCP', async t => {
  const f = await fixture(t);
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const call = async (op, params) => (await request(op, params)).json();
  const { data: env } = await call('getEnvironment');
  assert.ok(env.capabilities.includes('removeVaultRecord'));
  const { data: { vaults } } = await call('listVaults');
  const [active, other] = vaults;
  assert.equal((await call('removeVaultRecord', { vaultId: active.vaultId })).error.code, 'INVALID_ARGUMENT');
  assert.equal((await call('removeVaultRecord', {})).error.code, 'INVALID_ARGUMENT');
  assert.equal((await call('removeVaultRecord', { vaultId: randomUUID() })).error.code, 'NOT_FOUND');
  assert.deepEqual((await call('listVaults')).data.vaults, vaults);

  const folder = join(f.root, other.name);
  await mkdir(join(folder, 'assets'), { recursive: true });
  await writeFile(join(folder, 'note.md'), '---\ncustom: preserved\n---\n![](assets/photo.png)');
  await writeFile(join(folder, 'assets/photo.png'), Buffer.from([0, 1, 2]));
  const contents = () => Promise.all(['.memocard/vault.json', 'note.md', 'assets/photo.png'].map(file => readFile(join(folder, file))));
  const files = await contents();
  assert.equal((await f.host.command('access', { name: other.name, access: 'readOnly' })).error, undefined);
  const config = await f.config();
  const result = await call('removeVaultRecord', { vaultId: other.vaultId });
  assert.deepEqual(result.data.vaults, [active]);
  assert.deepEqual((await call('listVaults')).data.vaults, [active]);
  assert.equal((await call('activateVault', { vaultId: other.vaultId })).error.code, 'NOT_FOUND');
  assert.equal((await call('getEnvironment')).data.vaultBinding, env.vaultBinding);
  assert.deepEqual(await f.config(), config);
  assert.deepEqual(await contents(), files);

  assert.equal((await f.restart()).vaultName, active.name);
  const next = await webSession((await f.host.command('web-launch')).data.url);
  assert.deepEqual((await (await next('listVaults')).json()).data.vaults, [active]);
  assert.ok((await f.config()).vaults.some(v => v.vaultId === other.vaultId && v.access === 'readOnly'));
  assert.equal((await f.host.command('access', { name: other.name, access: 'off' })).error, undefined);
  assert.equal((await f.config()).vaultId, active.vaultId);
  assert.deepEqual(await contents(), files);
});

test('switching away, removing and reopening a folder restores the original vault and draft', async t => {
  const f = await fixture(t);
  const open = async () => webSession((await f.host.command('web-launch')).data.url);
  const first = await open();
  const { data: { vaults: [a, b] } } = await (await first('listVaults')).json();
  const draft = { id: randomUUID(), body: 'Unsaved text', tags: [] };
  assert.equal((await (await first('saveDraft', draft)).json()).ok, true);
  assert.equal((await f.host.command('switch', { name: b.name })).vaultName, b.name);
  const second = await open();
  const removed = await (await second('removeVaultRecord', { vaultId: a.vaultId })).json();
  assert.deepEqual(removed.data.vaults, [{ ...b, active: true }]);
  assert.equal((await f.host.command('reopen-first-folder')).vaultName, a.name);
  const reopened = await open();
  assert.deepEqual((await (await reopened('listVaults')).json()).data.vaults, [b, a]);
  const { data: { drafts } } = await (await reopened('getDrafts')).json();
  assert.ok(drafts.some(item => item.id === draft.id && item.body === draft.body));
});

test('removeVaultRecord also works when a registered folder is no longer available', async t => {
  const f = await fixture(t);
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const { data: { vaults: [active, missing] } } = await (await request('listVaults')).json();
  const folder = join(f.root, missing.name);
  await rm(folder, { recursive: true });
  const result = await (await request('removeVaultRecord', { vaultId: missing.vaultId })).json();
  assert.deepEqual(result.data.vaults, [active]);
  await assert.rejects(stat(folder), { code: 'ENOENT' });
});

test('a registered vault with missing or damaged metadata gives recovery steps without recreating its identity', async t => {
  const f = await fixture(t);
  const manifest = join(f.root, 'Vault B/.memocard/vault.json');
  const original = await readFile(manifest);
  await rm(manifest);
  const missing = await f.host.command('switch', { name: 'Vault B' });
  assert.match(missing.message, /缺少.*vault\.json.*从备份恢复/);
  await assert.rejects(stat(manifest), { code: 'ENOENT' });
  await writeFile(manifest, '{');
  const corrupt = await f.host.command('switch', { name: 'Vault B' });
  assert.match(corrupt.message, /无法解析笔记库元文件.*从备份恢复/);
  const replacement = { ...JSON.parse(original), vaultId: randomUUID() };
  await writeFile(manifest, JSON.stringify(replacement));
  const replaced = await f.host.command('switch', { name: 'Vault B' });
  assert.match(replaced.message, /笔记库身份.*重新选择/);
  assert.equal(replaced.vaultName, 'Vault A');
  await writeFile(manifest, original);
  assert.equal((await f.host.command('switch', { name: 'Vault B' })).vaultName, 'Vault B');
});

test('Web activateVault rotates Web sessions without moving MCP or granting the second vault access', async t => {
  const f = await fixture(t);
  const before = await f.config();
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const { data: { vaults } } = await (await request('listVaults')).json();
  const vaultId = vaults.find(v => v.name === 'Vault B').vaultId;
  const result = await (await request('activateVault', { vaultId })).json();
  assert.equal(result.ok, true);
  assert.equal((await request('getStatus')).status, 401);
  const next = await webSession(result.data.reconnectUrl);
  assert.equal((await (await next('getStatus')).json()).data.vaultId, vaultId);
  assert.equal((await f.call('getStatus')).data.vaultName, 'Vault A');
  assert.deepEqual(await f.config(), before);
  await assert.rejects(f.call('getStatus', { vaultId }), { code: 'VAULT_NOT_FOUND' });
  assert.equal((await f.restart()).vaultName, 'Vault B');
  assert.equal((await f.call('getStatus')).data.vaultName, 'Vault A');
});

test('a failed Web session update explains how to recover and permits retry', async t => {
  const f = await fixture(t);
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const { data: { vaults } } = await (await request('listVaults')).json();
  const vaultId = vaults.find(v => v.name === 'Vault B').vaultId;
  const restartFile = join(f.root, 'local/LocalWeb/restart.json');
  await rm(restartFile);
  await mkdir(restartFile);
  const failed = await (await request('activateVault', { vaultId })).json();
  assert.equal(failed.ok, false);
  assert.match(failed.error.message, /无法更新本机网页会话.*重启 MemoCard 服务/);
  assert.equal((await (await request('getStatus', { background: true })).json()).data.vaultName, 'Vault A');
  await rm(restartFile, { recursive: true });
  const retried = await (await request('activateVault', { vaultId })).json();
  assert.equal(retried.ok, true);
  assert.equal((await request('getStatus')).status, 401);
  const reconnected = await webSession(retried.data.reconnectUrl);
  assert.equal((await (await reconnected('getStatus', { background: true })).json()).data.vaultName, 'Vault B');
});

test('cancelling write authorization preserves the existing read-only connection and binding', async t => {
  const f = await fixture(t);
  const before = await f.call('getStatus'); const config = await f.config();
  assert.equal(f.host.ready.writes, false);
  await f.host.command('hold-picker');
  const opened = f.host.wait('picker'); const enable = f.host.command('enable'); await opened;
  await f.host.command('release-picker', { result: 'cancel' });
  const result = await enable;
  assert.equal(result.error, 'CANCELLED'); assert.equal(result.running, true);
  assert.equal(result.enabled, true); assert.equal(result.consent, false);
  assert.deepEqual((await f.call('getStatus')).binding, before.binding);
  assert.deepEqual(await f.config(), config);
  await assert.rejects(f.call('createNote', { binding: before.binding, body: 'must not write' }), { code: 'WRITE_DISABLED' });
});

for (const outcome of ['success', 'failure']) {
  test(`late startup restore ${outcome} preserves the explicitly selected vault and registry`, async t => {
    const f = await fixture(t);
    const held = f.host.wait('restore-held');
    const restoring = f.host.command('hold-restore');
    await held;
    assert.equal((await f.host.command('switch', { name: 'Vault B' })).vaultName, 'Vault B');
    await f.host.command('release-restore', { result: outcome });
    const finished = await restoring;
    assert.equal(finished.vaultName, 'Vault B');
    assert.equal(finished.data.connected, false, 'The superseded candidate must be closed');
    assert.equal((await f.restart()).vaultName, 'Vault B');
  });
}

test('shutdown invalidates a pending startup restore', async t => {
  const f = await fixture(t);
  const held = f.host.wait('restore-held');
  const restoring = f.host.command('hold-restore');
  await held;
  await f.host.command('shutdown');
  await f.host.command('release-restore', { result: 'success' });
  const finished = await restoring;
  assert.equal(finished.vaultName, '未选择笔记库');
  assert.equal(finished.data.connected, false, 'Shutdown must close the pending candidate');
});

test('a selection made before the startup task runs owns its restore attempt', async t => {
  const f = await fixture(t);
  assert.equal((await f.host.command('switch-before-restore')).vaultName, 'Vault B');
  assert.equal((await f.restart()).vaultName, 'Vault B');
});

test('local Web host dispatch preserves background indexing requests', async t => {
  const f = await fixture(t);
  const status = f.host.wait('web-status');
  await f.host.command('web-background');
  const response = (await status).data;
  assert.equal(response.ok, true);
  assert.equal(response.data.indexing?.phase, 'reading');
  assert.equal(response.data.coverage.indexed, 0);
  assert.equal(response.data.coverage.complete, false);
});

test('local Web startup publishes identity without a synchronous source scan', async t => {
  const f = await fixture(t);
  const status = f.host.wait('web-startup-status');
  await f.host.command('web-startup');
  const response = (await status).data;
  assert.equal(response.ok, true);
  assert.equal(response.data.indexing?.phase, 'reading');
  assert.equal(response.data.coverage.complete, false);
  assert.equal(response.sourceReads, 0);
});

test('disabling a pending confirmed start prevents late consent and persists the disabled state', async t => {
  const f = await fixture(t); await f.host.command('hold-start');
  const held = f.host.wait('held'); const enable = f.host.command('enable'); await held;
  await f.host.command('disable'); await f.host.command('release-start');
  const cancelled = await enable;
  assert.equal(cancelled.error, 'UNAUTHORIZED'); assert.equal(cancelled.running, false);
  assert.equal(cancelled.consent, false); assert.equal(cancelled.enabled, false);
  const restarted = await f.restart();
  assert.equal(restarted.running, false); assert.equal(restarted.enabled, false); assert.equal(restarted.consent, false);
});

test('a failed first write enable keeps MCP disabled and never persists a grant', async t => {
  const f = await fixture(t); await f.host.command('disable');
  await rm(f.path); await mkdir(f.path);
  const failed = await f.host.command('enable');
  assert.equal(failed.error, 'INVALID_ARGUMENT'); assert.equal(failed.enabled, false);
  assert.equal(failed.running, false); assert.equal(failed.consent, false);
  assert.equal((await f.restart()).enabled, false);
});

test('two failed overlapping enables preserve disabled state across a fresh process and allow a later explicit enable', async t => {
  const f = await fixture(t); await f.host.command('disable');
  await f.host.command('hold-start');
  const held = f.host.wait('held'); const first = f.host.command('enable'); const pending = await held;
  // Both attempts use a valid directory, but publication cannot replace a directory.
  await rm(f.path); await mkdir(f.path);
  let second; let earlier;
  try { second = await f.host.command('enable'); }
  finally { await f.host.command('release-start'); earlier = await first; }
  assert.equal(second.error, 'INVALID_ARGUMENT'); assert.equal(earlier.error, 'UNAUTHORIZED');
  // Remove the export fault before restarting, so only persisted consent can
  // prevent restoration; an invalid path must not hide an accidental re-enable.
  await rm(f.path, { recursive: true });
  const previousPID = f.host.child.pid;
  const restarted = await f.restart();
  assert.notEqual(f.host.child.pid, previousPID);
  for (const result of [pending, second, earlier, restarted]) {
    assert.equal(result.enabled, false); assert.equal(result.running, false);
    assert.equal(result.consent, false); assert.equal(result.writes, false);
  }
  await assert.rejects(stat(f.path), { code: 'ENOENT' });
  await assert.rejects(f.call('getStatus'), { code: 'CONFIG_UNAVAILABLE' });
  const enabled = await f.host.command('enable');
  assert.equal(enabled.error, undefined); assert.equal(enabled.enabled, true);
  assert.equal(enabled.writes, true); assert.equal(enabled.consent, true);
  const status = await f.call('getStatus');
  const created = await f.call('createNote', { binding: status.binding, id: randomUUID(), body: 'explicitly enabled after failed attempts' });
  const loaded = await f.call('getNote', { id: created.data.id });
  assert.equal(loaded.data.body, 'explicitly enabled after failed attempts');
  assert.equal(loaded.data.contentHash, created.data.contentHash);
});

test('a superseded automatic restore cannot replace or stop a newer manual write connection', async t => {
  const f = await fixture(t);
  await f.host.command('hold-start');
  const held = f.host.wait('held');
  const restoring = f.host.command('retry-mcp'); await held;
  let selected;
  try {
    const enabled = await f.host.command('enable');
    assert.equal(enabled.error, undefined); assert.equal(enabled.writes, true);
    selected = await f.call('getStatus');
  } finally { await f.host.command('release-start'); await restoring; }
  const current = await f.call('getStatus');
  assert.deepEqual(current.binding, selected.binding, 'Late cleanup must preserve the newer connection');
  assert.equal(current.data.vaultName, 'Vault A');
  assert.ok(current.data.capabilities.includes('updateNote'));
  const created = await f.call('createNote', { binding: current.binding, id: randomUUID(), body: 'new connection' });
  const loaded = await f.call('getNote', { id: created.data.id });
  assert.equal(loaded.data.body, 'new connection');
  const updated = await f.call('updateNote', { binding: loaded.binding, id: loaded.data.id,
    baseHash: loaded.data.contentHash, body: loaded.data.body + '\nappend' });
  const verified = await f.call('getNote', { id: loaded.data.id });
  assert.equal(verified.data.body, 'new connection\nappend');
  assert.equal(verified.data.contentHash, updated.data.contentHash);
});

test('cancelling reconfiguration leaves a writable connection usable while the picker is open and after cancellation', async t => {
  const f = await fixture(t); await f.host.command('enable');
  const before = await f.call('getStatus'); const config = await f.config();
  await f.host.command('hold-picker');
  const opened = f.host.wait('picker'); const enable = f.host.command('enable'); await opened;
  let during;
  try { during = await f.call('getStatus'); }
  finally { await f.host.command('release-picker', { result: 'cancel' }); await enable; }
  assert.deepEqual(during.binding, before.binding);
  assert.deepEqual(await f.config(), config);
  assert.deepEqual((await f.call('getStatus')).binding, before.binding);
  const created = await f.call('createNote', { binding: before.binding, id: randomUUID(), body: 'still writable' });
  assert.equal((await f.call('getNote', { id: created.data.id })).data.body, 'still writable');
});

test('a Web switch cancels a pending current-vault grant without disrupting the existing listener', async t => {
  const f = await fixture(t); await f.host.command('hold-start');
  const held = f.host.wait('held'); const enable = f.host.command('enable'); await held;
  let selected;
  try {
    assert.equal((await f.host.command('switch', { name: 'Vault B' })).running, true);
    selected = await f.call('getStatus');
  } finally { await f.host.command('release-start'); }
  const result = await enable;
  assert.equal(result.error, 'UNAUTHORIZED'); assert.equal(result.running, true);
  assert.equal(result.consent, false); assert.equal(result.enabled, true);
  assert.deepEqual((await f.call('getStatus')).binding, selected.binding);
  await assert.rejects(f.call('createNote', { binding: selected.binding, body: 'must not grant' }), { code: 'WRITE_DISABLED' });
});

for (const change of ['disable', 'switch']) {
  test(`confirming an old picker after ${change} cannot re-enable writes`, async t => {
    const f = await fixture(t); await f.host.command('hold-picker');
    const opened = f.host.wait('picker'); const enable = f.host.command('enable'); await opened;
    await f.host.command(change, change === 'switch' ? { name: 'Vault B' } : {});
    await f.host.command('release-picker');
    const result = await enable;
    assert.equal(result.error, 'CANCELLED'); assert.equal(result.consent, false);
    if (change === 'disable') { assert.equal(result.running, false); assert.equal(result.enabled, false); }
    else {
      assert.equal(result.vaultName, 'Vault B'); assert.equal(result.running, true);
      assert.ok(!(await f.call('getStatus')).data.capabilities.includes('createNote'));
    }
  });
}

test('a new process restores the selected vault, bookmarks and explicit consent, rotates credentials and continues version-checked writes', async t => {
  const f = await fixture(t);
  // Legacy consent is also restored by a completely new process without upgrading it.
  const legacyPID = f.host.child.pid;
  assert.equal((await f.restart()).writes, false); assert.notEqual(f.host.child.pid, legacyPID);
  await f.host.command('enable'); await f.host.command('switch', { name: 'Vault B' });
  const before = await f.call('getStatus'); const old = await f.config();
  const created = await f.call('createNote', { binding: before.binding, id: randomUUID(), body: 'before process restart' });
  const first = await f.call('getNote', { id: created.data.id });
  const previousPID = f.host.child.pid;
  const restored = await f.restart();
  assert.notEqual(f.host.child.pid, previousPID); assert.equal(restored.writes, true);
  assert.equal(restored.vaultName, 'Vault B'); assert.equal(restored.consent, true);
  const status = await f.call('getStatus'); const next = await f.config();
  assert.equal(status.binding.vaultId, before.binding.vaultId);
  assert.notEqual(status.binding.instanceId, before.binding.instanceId);
  assert.notEqual(next.token, old.token); assert.equal((await stat(f.path)).mode & 0o777, 0o600);
  const stale = join(f.root, 'old-credentials.json');
  await writeFile(stale, JSON.stringify({ ...old, port: next.port }), { mode: 0o600 });
  await assert.rejects(requestNativeWithBinding(stale, 'getStatus'), { code: 'UNAUTHORIZED' });
  await assert.rejects(f.call('updateNote', { binding: first.binding, id: first.data.id,
    baseHash: first.data.contentHash, body: 'stale instance must not write' }), { code: 'VAULT_CHANGED' });
  const fresh = await f.call('getNote', { id: first.data.id });
  assert.equal(fresh.data.body, first.data.body); assert.equal(fresh.data.contentHash, first.data.contentHash);
  const updated = await f.call('updateNote', { binding: fresh.binding, id: fresh.data.id,
    baseHash: fresh.data.contentHash, body: fresh.data.body + '\nafter process restart' });
  await assert.rejects(f.call('updateNote', { binding: fresh.binding, id: fresh.data.id,
    baseHash: fresh.data.contentHash, body: 'stale hash must not write' }), { code: 'HASH_CONFLICT' });
  const verified = await f.call('getNote', { id: fresh.data.id });
  assert.equal(verified.data.body, 'before process restart\nafter process restart');
  assert.equal(verified.data.contentHash, updated.data.contentHash);
  await f.host.command('disable');
  const disabled = await f.restart();
  assert.equal(disabled.running, false); assert.equal(disabled.consent, false); assert.equal(disabled.enabled, false);
});

test('real MCP delete/restore preserves hashes and unrelated notes across vault switches and a fresh host process', async t => {
  const f = await fixture(t);
  const client = new Client({ name: 'service-trash-regression', version: '0.1.0' });
  t.after(() => client.close());
  await client.connect(new StdioClientTransport({ command: process.execPath,
    args: [join(repository, 'apps/mcp/src/index.ts'), '--connection-file', f.path], stderr: 'pipe' }));
  const call = (name, args = {}) => client.callTool({ name, arguments: args });
  const data = async (name, args = {}) => {
    const result = await call(name, args);
    assert.equal(result.isError, undefined, JSON.stringify(result));
    return result.structuredContent;
  };
  const rejected = async (name, args, code) => {
    const result = await call(name, args);
    assert.equal(result.isError, true);
    if (code) assert.equal(JSON.parse(result.content[0].text).error.code, code);
  };
  let status = await data('get_status');
  assert.deepEqual((await data('list_trash')).notes, []);
  for (const [name, args] of [
    ['delete_note', { id: randomUUID() }], ['restore_note', { trashKey: randomUUID() + '/notes/test.md' }],
  ]) await rejected(name, { ...args, binding: status.binding, baseHash: 'a'.repeat(64) }, 'WRITE_DISABLED');
  await f.host.command('enable'); status = await data('get_status');
  const keep = await data('create_note', { binding: status.binding, id: randomUUID(), body: 'untouched sentinel #keep' });
  const id = randomUUID();
  await data('create_note', { binding: status.binding, id, title: '临时测试 · MCP 删除与恢复 · ' + id.slice(0, 8), body: 'temporary #trash-regression' });
  const initial = await data('get_note', { id });
  await data('update_note', { binding: initial.binding, id, baseHash: initial.contentHash, body: initial.body + '\nlatest content' });
  await rejected('delete_note', { binding: initial.binding, id, baseHash: initial.contentHash }, 'HASH_CONFLICT');
  const fresh = await data('get_note', { id });
  const removed = await data('delete_note', { binding: fresh.binding, id, baseHash: fresh.contentHash });
  assert.deepEqual(removed.binding, fresh.binding);
  assert.equal(removed.contentHash, fresh.contentHash);
  assert.equal((await data('list_trash')).notes[0].trashKey, removed.trashKey);
  await rejected('get_note', { id }, 'NOTE_NOT_FOUND');
  assert.ok(!(await data('search_notes')).notes.some(note => note.id === id));
  assert.ok(!(await data('list_tags')).tags.some(tag => tag.name === 'trash-regression'));
  const archived = await data('get_trashed_note', { trashKey: removed.trashKey });
  assert.equal(archived.note.body, fresh.body); assert.equal(archived.note.contentHash, fresh.contentHash);
  await rejected('restore_note', { binding: archived.binding, trashKey: archived.trashKey, baseHash: initial.contentHash }, 'HASH_CONFLICT');
  await f.host.command('switch', { name: 'Vault B' });
  assert.deepEqual((await data('get_status')).binding, fresh.binding);
  await f.host.command('access', { name: 'Vault B', access: 'readWrite' });
  const vaultId = (await f.config()).vaults.find(v => v.name === 'Vault B').vaultId;
  status = await data('get_status', { vaultId });
  await data('create_note', { binding: status.binding, id, body: fresh.body });
  const clone = await data('get_note', { id, vaultId });
  await f.host.command('access', { name: 'Vault A', access: 'off' });
  for (const [name, args] of [['delete_note', { id }], ['restore_note', { trashKey: archived.trashKey }]]) {
    await rejected(name, { ...args, binding: fresh.binding, baseHash: fresh.contentHash }, 'VAULT_CHANGED');
  }
  assert.equal((await data('get_note', { id })).contentHash, clone.contentHash);
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  await f.host.command('access', { name: 'Vault B', access: 'off' });
  await f.host.command('switch', { name: 'Vault A' });
  const beforeRestart = await data('get_trashed_note', { trashKey: archived.trashKey });
  const oldPID = f.host.child.pid;
  assert.equal((await f.restart()).writes, true);
  assert.notEqual(f.host.child.pid, oldPID);
  status = await data('get_status');
  assert.equal(status.binding.vaultId, fresh.binding.vaultId);
  assert.notEqual(status.binding.instanceId, beforeRestart.binding.instanceId);
  for (const [name, args] of [['delete_note', { id }], ['restore_note', { trashKey: archived.trashKey }]]) {
    await rejected(name, { ...args, binding: beforeRestart.binding, baseHash: fresh.contentHash }, 'VAULT_CHANGED');
  }
  const reread = await data('get_trashed_note', { trashKey: archived.trashKey });
  assert.deepEqual(reread.binding, status.binding);
  const restored = await data('restore_note', { binding: reread.binding, trashKey: reread.trashKey, baseHash: reread.note.contentHash });
  assert.equal(restored.id, id); assert.equal(restored.body, undefined);
  const loaded = await data('get_note', { id });
  assert.deepEqual(loaded.binding, status.binding);
  assert.equal(loaded.body, fresh.body); assert.equal(loaded.contentHash, restored.contentHash);
  assert.equal(loaded.contentHash, fresh.contentHash);
  assert.deepEqual((await data('list_trash')).notes, []);
  await rejected('get_trashed_note', { trashKey: reread.trashKey });
  const updated = await data('update_note', { binding: loaded.binding, id, baseHash: loaded.contentHash, body: loaded.body + '\nrestored and editable' });
  assert.equal((await data('get_note', { id })).contentHash, updated.contentHash);
  assert.equal((await data('get_note', { id: keep.id })).contentHash, keep.contentHash);
  for (const name of ['permanently_delete_note', 'empty_trash']) await rejected(name, {});
});

test('MCP restore rereads changed archives, rejects unsafe keys and cannot overwrite a newer active identity', async t => {
  const f = await fixture(t); await f.host.command('enable');
  const status = await f.call('getStatus');
  const original = await f.call('createNote', { binding: status.binding, id: randomUUID(), body: 'archived content' });
  const removed = await f.call('deleteNote', { binding: original.binding, id: original.data.id, baseHash: original.data.contentHash });
  const args = { binding: removed.binding, trashKey: removed.data.trashKey, baseHash: original.data.contentHash };
  const path = join(f.root, 'Vault A', '.memocard/trash', removed.data.trashKey);
  await writeFile(path, (await readFile(path, 'utf8')) + '\nexternal archive edit');
  await assert.rejects(f.call('restoreNote', args), { code: 'HASH_CONFLICT' });
  const archived = await f.call('getTrashedNote', { trashKey: args.trashKey });
  assert.notEqual(archived.data.note.contentHash, args.baseHash);
  for (const trashKey of [randomUUID() + '/../outside.md', randomUUID() + '/notes/../../outside.md']) {
    await assert.rejects(f.call('getTrashedNote', { trashKey }), { code: 'PATH_NOT_ALLOWED' });
    await assert.rejects(f.call('restoreNote', { ...args, trashKey }), { code: 'PATH_NOT_ALLOWED' });
  }
  const active = await f.call('createNote', { binding: archived.binding, id: original.data.id, body: 'new active identity must survive' });
  await assert.rejects(f.call('restoreNote', { ...args, baseHash: archived.data.note.contentHash }), { code: 'DUPLICATE_ID' });
  assert.equal((await f.call('getNote', { id: active.data.id })).data.contentHash, active.data.contentHash);
  assert.equal((await f.call('getTrashedNote', { trashKey: args.trashKey })).data.note.contentHash, archived.data.note.contentHash);
  await assert.rejects(f.call('permanentlyDeleteNote', args), { code: 'OPERATION_DENIED' });
});

async function vaultClient(t, file) {
  const client = new Client({ name: 'multi-vault-service-regression', version: '1' });
  t.after(() => client.close());
  const entry = process.env.MEMOCARD_KNOWLEDGE_WEB === '1' ? 'apps/mcp/dist/index.js' : 'apps/mcp/src/index.ts';
  await client.connect(new StdioClientTransport({ command: process.execPath,
    args: [join(repository, entry), '--connection-file', file], stderr: 'pipe' }));
  return async (name, args = {}, expected) => {
    const result = await client.callTool({ name, arguments: args });
    if (expected) {
      assert.equal(result.isError, true, name);
      assert.equal(JSON.parse(result.content[0].text).error.code, expected);
      return;
    }
    assert.equal(result.isError, undefined, JSON.stringify(result.content));
    return result.structuredContent;
  };
}

test('one MCP client reads two vaults with matching note IDs, scoped permissions and stable Web-independent bindings', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const access = async (name, access) => {
    const result = await f.host.command('access', { name, access });
    assert.equal(result.error, undefined, result.message);
  };
  const legacy = await call('list_vaults');
  assert.deepEqual(legacy.vaults.map(v => [v.vaultName, v.access]), [['Vault A', 'readOnly']]);
  await access('Vault A', 'readWrite');
  const a = await call('get_status');
  const id = randomUUID();
  await call('create_note', { binding: a.binding, id, title: 'Same', body: '共同关键词 A #shared #alpha' });
  await access('Vault B', 'readWrite');
  const { vaults } = await call('list_vaults');
  assert.equal(vaults.length, 2);
  assert.equal((await stat(f.path)).mode & 0o777, 0o600);
  const bId = vaults.find(v => v.vaultName === 'Vault B').vaultId;
  const b = await call('get_status', { vaultId: bId });
  const bNote = await call('create_note', { binding: b.binding, id, title: 'Same', body: '共同关键词 B #shared #beta' });
  await access('Vault B', 'readOnly');
  const permissions = await call('list_vaults');
  assert.deepEqual(permissions.vaults.map(v => v.access), ['readWrite', 'readOnly']);
  const bRead = await call('get_status', { vaultId: bId });
  const direct = join(f.root, 'read-only-listener.json');
  await writeFile(direct, JSON.stringify((await f.config()).vaults.find(v => v.vaultId === bId).connection), { mode: 0o600 });
  await assert.rejects(requestNativeWithBinding(direct, 'createNote', { binding: bRead.binding, body: 'direct' }), { code: 'WRITE_DISABLED' });
  assert.notDeepEqual(bRead.binding, b.binding);
  assert.ok(!bRead.capabilities.includes('createNote'));
  assert.deepEqual((await call('get_status', { vaultId: a.vaultId })).binding, a.binding);
  for (const op of ['get_status', 'get_note', 'list_trash', 'get_trashed_note']) {
    const args = op === 'get_note' ? { id } : op === 'get_trashed_note' ? { trashKey: 'any' } : {};
    await call(op, args, 'VAULT_REQUIRED');
  }
  const [first, second] = await Promise.all([a.vaultId, bId].map(vaultId => call('get_note', { id, vaultId })));
  assert.match(first.body, /关键词 A/);
  assert.match(second.body, /关键词 B/);
  assert.deepEqual(second.binding, bRead.binding);
  for (const tool of ['list_notes', 'list_changes', 'list_proposals']) await call(tool, {}, 'VAULT_REQUIRED');
  for (const note of [first, second]) {
    const batch = await call('get_notes', { vaultId: note.binding.vaultId, ids: [id] });
    assert.equal(batch.notes[0].body, note.body);
    assert.deepEqual(batch.binding, note.binding);
  }
  const checkpointA = (await call('list_changes', { vaultId: a.vaultId })).checkpoint;
  await call('list_changes', { vaultId: bId, cursor: checkpointA }, 'STALE_CURSOR');
  assert.deepEqual((await call('list_changes', { vaultId: a.vaultId, cursor: checkpointA })).changes, []);
  await call('update_note', { binding: b.binding, id, body: 'stale', baseHash: bNote.contentHash }, 'VAULT_CHANGED');
  await call('create_note', { binding: { ...a.binding, vaultId: bId }, body: 'wrong target' }, 'VAULT_CHANGED');
  for (const [name, args] of [
    ['create_note', { body: 'denied' }], ['update_note', { id, body: 'denied', baseHash: second.contentHash }],
    ['delete_note', { id, baseHash: second.contentHash }], ['restore_note', { trashKey: 'key', baseHash: second.contentHash }],
  ]) await call(name, { ...args, binding: bRead.binding }, 'WRITE_DISABLED');
  const all = await call('search_notes', { query: '共同关键词', tags: ['shared'] });
  assert.equal(all.binding, undefined);
  assert.equal(all.coverage.complete, true);
  assert.equal(all.coverage.indexed, 2);
  assert.deepEqual(new Set(all.notes.map(n => n.vaultId)), new Set([a.vaultId, bId]));
  for (const n of all.notes) {
    assert.equal(n.id, id);
    assert.equal(n.vaultName, n.vaultId === bId ? 'Vault B' : 'Vault A');
    assert.equal(n.sourceUrl, 'memocard://note/' + id + '?vault=' + n.vaultId);
  }
  assert.deepEqual((await call('search_notes', { vaultIds: [bId] })).notes.map(n => n.body), [second.body]);
  assert.equal((await call('list_tags')).tags.find(t => t.name === 'shared').count, 2);
  assert.equal((await call('list_tags', { vaultId: a.vaultId })).tags.find(t => t.name === 'shared').count, 1);
  const page = await call('search_notes', { limit: 1 });
  const config = await f.config();
  const request = await webSession((await f.host.command('web-launch')).data.url);
  const initialWebBinding = (await (await request('getEnvironment')).json()).data.vaultBinding;
  const switched = await (await request('activateVault', { vaultId: bId })).json();
  const other = await webSession(switched.data.reconnectUrl);
  assert.equal((await (await other('getEnvironment')).json()).data.mcpWritesEnabled, false);
  assert.deepEqual(await f.config(), config);
  const next = await call('search_notes', { cursor: page.nextCursor, limit: 1 });
  assert.equal(next.nextCursor, null);
  assert.notEqual(page.notes[0].vaultId, next.notes[0].vaultId);
  await call('search_notes', { cursor: page.nextCursor, limit: 1, query: 'new query' }, 'CURSOR_QUERY_MISMATCH');
  await call('update_note', { binding: first.binding, id, body: 'A edited from MCP', baseHash: first.contentHash });
  assert.equal((await call('get_note', { id, vaultId: bId })).contentHash, bNote.contentHash);
  await call('search_notes', { cursor: page.nextCursor, limit: 1 }, 'STALE_CURSOR');
  const back = await (await other('activateVault', { vaultId: a.vaultId })).json();
  const original = await webSession(back.data.reconnectUrl);
  const { vaultBinding } = (await (await original('getEnvironment')).json()).data;
  assert.notEqual(vaultBinding, initialWebBinding);
  assert.equal((await (await original('getNote', { id, vaultBinding: initialWebBinding })).json()).error.code, 'UNAUTHORIZED');
  assert.equal((await (await original('getNote', { id, vaultBinding })).json()).data.body, 'A edited from MCP');
  assert.deepEqual(await f.config(), config);
  await f.restart();
  assert.deepEqual((await call('list_vaults')).vaults.map(v => v.access), ['readWrite', 'readOnly']);
  const freshA = await call('get_status', { vaultId: a.vaultId });
  assert.notDeepEqual(freshA.binding, a.binding);
  await access('Vault B', 'off');
  await call('get_note', { id, vaultId: bId }, 'VAULT_NOT_FOUND');
  await call('search_notes', { vaultIds: [a.vaultId, bId] }, 'VAULT_NOT_FOUND');
  assert.deepEqual((await call('get_status')).binding, freshA.binding);
  assert.deepEqual((await call('search_notes')).notes.map(n => n.body), ['A edited from MCP']);
  await f.host.command('switch', { name: 'Vault B' });
  await f.restart();
  assert.deepEqual((await call('list_vaults')).vaults.map(v => v.vaultId), [a.vaultId]);
});

test('MCP cannot reach a nested vault through a writable parent, even with a valid Web note ID and hash', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  const parent = await call('get_status');
  const original = join(f.root, 'Vault B'), nested = join(f.root, 'Vault A', 'Vault B');
  await writeFile(join(original, 'Nested.md'), 'nested fixture #private');
  await rename(original, nested);
  const web = await webSession((await f.host.command('web-launch')).data.url);
  await (await web('getStatus')).json();
  const page = (await (await web('queryNotes', { query: 'nested fixture' })).json()).data;
  const [note] = page.notes;
  assert.equal(note.relativePath, 'Vault B/Nested.md');
  const scope = { vaultId: parent.vaultId };
  await call('search_notes', scope, 'OVERLAPPING_VAULT');
  await call('get_note', { ...scope, id: note.id }, 'OVERLAPPING_VAULT');
  await call('list_tags', scope, 'OVERLAPPING_VAULT');
  await call('update_note', { binding: parent.binding, id: note.id, baseHash: note.contentHash, body: 'blocked' }, 'OVERLAPPING_VAULT');
  assert.equal(await readFile(join(nested, 'Nested.md'), 'utf8'), note.body);
  const grant = await f.host.command('access', { name: 'Vault B', access: 'readOnly' });
  assert.equal(grant.error, undefined, grant.message);
  const { vaults } = await call('list_vaults');
  assert.equal(vaults[0].error, 'OVERLAPPING_VAULT');
  assert.equal(vaults[1].access, 'readOnly');
  const result = await call('search_notes', { query: 'nested fixture' });
  assert.equal(result.coverage.complete, false);
  assert.deepEqual(result.notes.map(n => n.vaultId), [vaults[1].vaultId]);
  await call('delete_note', { binding: parent.binding, id: note.id, baseHash: note.contentHash }, 'OVERLAPPING_VAULT');
  await f.host.command('access', { name: 'Vault B', access: 'off' });
  await call('search_notes', {}, 'OVERLAPPING_VAULT');
  await rename(nested, original);
  assert.deepEqual((await call('get_status')).binding, parent.binding);
  assert.deepEqual((await call('search_notes')).notes, []);
});

test('a vault that goes offline while running does not block reads of the remaining vaults', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  await f.host.command('access', { name: 'Vault B', access: 'readWrite' });
  const [a, b] = (await call('list_vaults')).vaults;
  const { binding } = await call('get_status', { vaultId: b.vaultId });
  await call('create_note', { binding, body: 'available #other' });
  const folder = join(f.root, 'Vault A'), moved = join(f.root, 'Detached A');
  const manifest = join(folder, '.memocard/vault.json');
  const original = await readFile(manifest);
  async function partial(code) {
    const { vaults } = await call('list_vaults');
    assert.deepEqual(vaults.map(v => v.connected), [false, true]);
    assert.equal(vaults[0].error, code);
    assert.equal(vaults[0].binding, undefined);
    assert.deepEqual(vaults[1].binding, binding);
    const page = await call('search_notes', { query: 'available' });
    assert.equal(page.coverage.complete, false);
    assert.deepEqual(page.notes.map(note => note.vaultId), [b.vaultId]);
    const tags = await call('list_tags');
    assert.equal(tags.coverage.complete, false);
    assert.equal(tags.tags.find(tag => tag.name === 'other').count, 1);
    await call('search_notes', { vaultId: a.vaultId }, code);
    await call('list_changes', { vaultId: a.vaultId }, code);
    assert.equal((await call('list_changes', { vaultId: b.vaultId })).changes.length, 1);
  }
  await rename(folder, moved);
  await partial('INVALID_LOCAL_DATA');
  await rename(moved, folder);
  await writeFile(manifest, JSON.stringify({ ...JSON.parse(original), formatVersion: 200 }));
  await partial('UNSUPPORTED_FORMAT');
  await writeFile(manifest, original);
  assert.equal((await call('search_notes')).coverage.complete, true);
});

test('MCP restores other grants when the Web vault is unavailable and reports partial search coverage', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const a = await call('get_status');
  const result = await f.host.command('access', { name: 'Vault B', access: 'readWrite' });
  assert.equal(result.error, undefined, result.message);
  const b = (await call('list_vaults')).vaults.find(v => v.vaultName === 'Vault B');
  const status = await call('get_status', { vaultId: b.vaultId });
  await call('create_note', { binding: status.binding, id: randomUUID(), body: 'independent #offline' });
  await rm(join(f.root, 'Vault A'), { recursive: true });
  const restored = await f.restart();
  assert.equal(restored.running, true);
  assert.equal(restored.vaultName, '未选择笔记库');
  const page = await call('search_notes');
  assert.equal(page.coverage.complete, false);
  assert.equal(page.vaults.find(v => v.vaultId === a.vaultId).error, 'VAULT_UNAVAILABLE');
  assert.deepEqual(page.notes.map(n => n.vaultId), [b.vaultId]);
  assert.equal((await call('list_tags')).coverage.complete, false);
  await call('get_status', { vaultId: a.vaultId }, 'VAULT_UNAVAILABLE');
  await f.host.command('access', { name: 'Vault A', access: 'off' });
  assert.equal((await call('get_status')).vaultId, b.vaultId);
});

test('a failed export grants no new vault and a downgrade revokes old write consent even if export fails', async t => {
  const f = await fixture(t);
  await f.host.command('enable');
  const original = await f.call('getStatus');
  const oldPath = join(f.root, 'old.json');
  await rename(f.path, oldPath);
  await mkdir(f.path);
  const change = (name, access) => f.host.command('access', { name, access });
  assert.equal((await change('Vault B', 'readWrite')).error, 'INVALID_ARGUMENT');
  assert.deepEqual((await requestNativeWithBinding(oldPath, 'getStatus')).binding, original.binding);
  assert.equal((await change('Vault A', 'readOnly')).error, 'INVALID_ARGUMENT');
  await assert.rejects(requestNativeWithBinding(oldPath, 'createNote', { binding: original.binding, body: 'denied' }));
  await rm(f.path, { recursive: true });
  assert.equal((await f.restart()).writes, false);
  assert.equal((await f.config()).version, 1);
  assert.equal((await f.call('getStatus')).data.vaultName, 'Vault A');
});

test('legacy write consent migrates only to the previously connected vault', async t => {
  const f = await fixture(t);
  await f.host.command('legacy-write');
  assert.equal((await f.restart()).writes, true);
  const a = await f.call('getStatus');
  assert.equal(a.data.vaultName, 'Vault A');
  await f.host.command('switch', { name: 'Vault B' });
  assert.deepEqual((await f.call('getStatus')).binding, a.binding);
  await f.host.command('access', { name: 'Vault B', access: 'readOnly' });
  assert.equal((await f.restart()).vaultName, 'Vault B');
  const { vaults } = await f.config();
  assert.deepEqual(vaults.map(v => [v.name, v.access]), [['Vault A', 'readWrite'], ['Vault B', 'readOnly']]);
  await f.host.command('disable');
  assert.equal((await f.restart()).running, false);
  await f.host.command('access', { name: 'Vault B', access: 'readOnly' });
  const only = await f.call('getStatus');
  assert.equal(only.data.vaultName, 'Vault B');
  assert.ok(!only.data.capabilities.includes('createNote'));
  await assert.rejects(f.call('getStatus', { vaultId: a.binding.vaultId }), { code: 'VAULT_NOT_FOUND' });
});

test('knowledge rules can narrow a retained MCP grant after removing its Web shortcut', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const name = 'Vault B';
  const web = await webSession((await f.host.command('web-launch')).data.url);
  await writeFile(join(f.root, name, '公开.md'), '可查看');
  await writeFile(join(f.root, name, '私人.md'), '保留原文');
  assert.equal((await f.host.command('access', { name, access: 'readWrite' })).error, undefined);
  const { vaultId } = (await call('list_vaults')).vaults.find(v => v.vaultName === name);
  const result = await (await web('removeVaultRecord', { vaultId })).json();
  assert.equal(result.data.vaults.some(v => v.vaultId === vaultId), false);
  await f.restart();
  assert.equal((await f.host.command('rules', { name, rules: 'read 公开.md' })).error, undefined);
  const next = await webSession((await f.host.command('web-launch')).data.url);
  assert.equal((await (await next('listVaults')).json()).data.vaults.some(v => v.vaultId === vaultId), false);
  assert.deepEqual((await call('list_notes', { vaultId })).notes.map(n => n.title), ['公开']);
  assert.equal((await call('list_vaults')).vaults.find(v => v.vaultId === vaultId).access, 'readOnly');
  assert.equal((await f.host.command('access', { name, access: 'off' })).error, undefined);
  await call('list_notes', { vaultId }, 'VAULT_NOT_FOUND');
  assert.equal(await readFile(join(f.root, name, '私人.md'), 'utf8'), '保留原文');
});

test('knowledge scopes can be prepared offline and survive revoke and regrant without widening access', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const name = 'Vault B';
  await writeFile(join(f.root, name, '可见.md'), '可见内容');
  await writeFile(join(f.root, name, '个人.md'), '本人保留 #私密');
  const policy = rules => f.host.command('rules', { name, rules });
  const grant = access => f.host.command('access', { name, access });
  const initial = await call('get_status');
  assert.equal((await policy('read 可见.md\nfield mc_project')).error, undefined);
  assert.ok((await policy('write ../')).error);
  assert.deepEqual((await call('get_status')).binding, initial.binding);
  assert.equal((await call('list_vaults')).vaults.length, 1);
  for (let round = 0; round < 2; round++) {
    assert.equal((await grant('readWrite')).error, undefined);
    const { vaults } = await call('list_vaults');
    const b = vaults.find(v => v.vaultName === name);
    assert.equal(b.access, 'readOnly');
    const args = { vaultId: b.vaultId };
    assert.deepEqual((await call('list_notes', args)).notes.map(n => n.title), ['可见']);
    const search = await call('search_notes');
    assert.doesNotMatch(JSON.stringify(search), /个人|保留|私密/);
    assert.equal(search.vaults.find(v => v.vaultId === b.vaultId).access, 'readOnly');
    await call('create_note', { binding: b.binding, body: '不可写' }, 'WRITE_DISABLED');
    await grant('off');
    await call('list_notes', args, 'VAULT_NOT_FOUND');
    await f.restart();
  }
  assert.equal((await policy('')).error, undefined);
  await grant('readOnly');
  assert.equal((await call('search_notes')).notes.length, 2);
});

test('knowledge Web status reflects the effective write scope of its own vault', async t => {
  const f = await fixture(t);
  const name = 'Vault A';
  const web = await webSession((await f.host.command('web-launch')).data.url);
  const writable = async () => (await (await web('getEnvironment')).json()).data.mcpWritesEnabled;
  assert.equal((await f.host.command('access', { name, access: 'readWrite' })).error, undefined);
  assert.equal(await writable(), true);
  assert.equal((await f.host.command('rules', { name, rules: 'read *' })).error, undefined);
  assert.equal(await writable(), false);
});

test('knowledge scope, projections, attributed paragraphs, conditional patch and replay across revocation', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const rule = async rules => {
    const response = await f.host.command('rules', { name: 'Vault A', rules });
    assert.equal(response.error, undefined, JSON.stringify(response));
  };
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  const before = await call('get_status');
  const id = randomUUID(), other = randomUUID(), hidden = randomUUID();
  const root = join(f.root, 'Vault A');
  const file = await call('create_note', { binding: before.binding, id, title: '旧稿', body: '先在南岸试行\nAI 假设开通轮渡\n#公开 ![[photo.png]]' });
  await call('create_note', { binding: before.binding, id: other, title: '线索', body: '[[旧稿]] #公开' });
  await call('create_note', { binding: before.binding, id: hidden, title: '私密', body: 'secret-only #classified' });
  const path = join(root, file.relativePath);
  const origins = [{ quote: '先在南岸试行', kind: 'decision', source: '会议 A' },
    { quote: 'AI 假设开通轮渡', kind: 'example', source: '模型 A' }];
  const header = '---\r\nforeign: {key: [1, 2]} # keep\r\nmc_kind: 旧稿\r\nmc_origins: ' + JSON.stringify(JSON.stringify(origins)) + '\r\n---\r\n';
  const body = await readFile(path, 'utf8');
  await writeFile(path, header + body);
  const related = await call('discover_notes', { query: '渡船' });
  assert.equal(related.mode, 'local-ppmi');
  assert.equal(related.results[0].id, id);
  assert.equal(related.results[0].confirmedDecision, false);
  const old = await call('list_changes');
  const legacyPage = await call('search_notes', { limit: 1 });
  await rule('read *\nhide 私密.md\nwrite id:' + id + '\nfield mc_project');
  const { binding, coverage, capabilities } = await call('get_status');
  assert.ok(!capabilities.includes('createNote'));
  assert.ok(capabilities.includes('patchProperty'));
  assert.equal((await call('list_vaults')).vaults[0].access, 'readWrite');
  assert.notDeepEqual(binding, before.binding);
  assert.equal(coverage.indexed, 2);
  await call('list_changes', { cursor: old.checkpoint }, 'STALE_CURSOR');
  await call('search_notes', { limit: 1, cursor: legacyPage.nextCursor }, 'CURSOR_QUERY_MISMATCH');
  for (const name of ['search_notes', 'list_tags', 'list_properties', 'list_notes', 'list_changes']) {
    assert.doesNotMatch(JSON.stringify(await call(name)), /classified|secret-only|私密/);
  }
  await call('get_note', { id: hidden }, 'NOTE_NOT_FOUND');
  await call('get_links', { id: hidden }, 'NOTE_NOT_FOUND');
  await call('list_history', { id: hidden }, 'NOTE_NOT_FOUND');
  assert.deepEqual((await call('discover_notes', { query: 'secret-only' })).results, []);
  await call('discover_notes', { relatedTo: hidden }, 'NOTE_NOT_FOUND');
  const batch = await call('get_notes', { ids: [id, other, hidden] });
  assert.deepEqual(batch.unavailable, [hidden]);
  assert.deepEqual(batch.notes.map(n => n.access), ['write', 'read']);
  assert.deepEqual(batch.notes[0].origins.passages.map(p => p.confirmedDecision), [true, false]);
  assert.equal(batch.notes[1].origins.attribution, 'unknown');
  const baseHash = batch.notes[0].contentHash;
  const catalog = await call('list_properties');
  assert.deepEqual(catalog.allowedFields, ['mc_project']);
  assert.deepEqual(catalog.fields.mc_kind, ['text']);
  const page = await call('list_notes', { limit: 1 });
  assert.ok(!('body' in page.notes[0]));
  assert.doesNotMatch(JSON.stringify(await call('list_notes')), /先在南岸试行|AI 假设开通/);
  assert.notEqual((await call('list_notes', { limit: 1, cursor: page.nextCursor })).notes[0].id, page.notes[0].id);
  const first = await call('list_changes', { limit: 1 });
  const initial = await call('list_changes', { limit: 1, cursor: first.nextCursor });
  assert.ok(initial.checkpoint);
  assert.deepEqual(initial.changes, (await call('list_changes', { limit: 1, cursor: first.nextCursor })).changes);
  const patch = { binding, id, baseHash, name: 'mc_project', value: '港湾' };
  await call('patch_property', { ...patch, name: 'mc_stage' }, 'WRITE_DISABLED');
  await call('patch_property', { ...patch, id: other }, 'WRITE_DISABLED');
  await call('update_note', { binding, id: other, baseHash, body: 'denied' }, 'WRITE_DISABLED');
  await call('update_note', { binding, id, baseHash, title: 'rename', body }, 'WRITE_DISABLED');
  await call('create_note', { binding, body }, 'WRITE_DISABLED');
  await call('update_note', { binding, id, baseHash, body: '---\nmc_origins: fake\n---\n' }, 'INVALID_PARAMS');
  await call('update_note', { binding, id, baseHash, body: '\uFEFF---\r\nmc_origins: fake\r\n---\r\n' }, 'INVALID_PARAMS');
  const saved = await call('patch_property', patch);
  await call('patch_property', patch, 'HASH_CONFLICT');
  const source = await readFile(path, 'utf8');
  assert.ok(source.includes('foreign: {key: [1, 2]} # keep\r\n'));
  assert.ok(source.endsWith(body));
  assert.deepEqual((await call('list_notes', { fields: { mc_project: '港湾' } })).notes.map(n => n.id), [id]);
  await call('list_notes', { cursor: page.nextCursor, limit: 1 }, 'STALE_CURSOR');
  await call('list_changes', { limit: 1, cursor: first.nextCursor }, 'STALE_CURSOR');
  const delta = await call('list_changes', { cursor: initial.checkpoint });
  assert.equal(delta.changes.find(n => n.id === id).kind, 'modified');
  assert.equal(delta.changes.find(n => n.id === other).kind, 'modified');
  const deletion = await call('delete_note', { binding, id, baseHash: saved.contentHash });
  const gone = await call('list_changes', { cursor: delta.checkpoint });
  assert.ok(gone.changes.some(n => n.id === id && n.kind === 'removed'));
  await call('restore_note', { binding, trashKey: deletion.trashKey, baseHash: deletion.contentHash });
  const back = await call('list_changes', { cursor: gone.checkpoint });
  assert.ok(back.changes.some(n => n.id === id && n.kind === 'restored'));
  await f.restart();
  await call('list_changes', { cursor: back.checkpoint }, 'STALE_CURSOR');
  await call('get_note', { id: hidden }, 'NOTE_NOT_FOUND');
  await call('patch_property', patch, 'VAULT_CHANGED');
  const next = await call('get_note', { id });
  const deleted = await call('delete_note', { binding: next.binding, id, baseHash: next.contentHash });
  await rule('write *\nread 线索.md\nhide *\nread 线索.md\nfield mc_project');
  assert.equal((await call('list_vaults')).vaults[0].access, 'readOnly');
  assert.deepEqual((await call('list_properties')).allowedFields, []);
  assert.ok(!(await call('get_status')).capabilities.includes('updateNote'));
  assert.deepEqual((await call('list_trash')).notes, []);
  await call('get_trashed_note', { trashKey: deleted.trashKey }, 'NOTE_NOT_FOUND');
  await call('restore_note', { binding: (await call('get_status')).binding, trashKey: deleted.trashKey, baseHash: deleted.contentHash }, 'WRITE_DISABLED');
  const web = await webSession((await f.host.command('web-launch')).data.url);
  assert.equal((await (await web('listNotes')).json()).data.notes.length, 2);
});

test('knowledge assistant edits cannot change the title in body or reactivate a stale decision', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const path = join(f.root, 'Vault A', '旧稿.md');
  const origins = [{ kind: 'decision', quote: '旧决定', source: '曾经' }];
  const raw = '---\nmc_origins: ' + JSON.stringify(JSON.stringify(origins)) + '\n---\n已撤回';
  await writeFile(path, raw);
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  await f.host.command('rules', { name: 'Vault A', rules: 'write 旧稿.md' });
  const { binding, notes: [{ id, contentHash: baseHash }] } = await call('list_notes');
  const update = { binding, id, baseHash };
  for (const body of ['\n<!-- memocard:title=Other -->\n已撤回', '旧决定\n已撤回']) {
    await call('update_note', { ...update, body }, 'INVALID_PARAMS');
    await call('submit_proposal', { binding, id: randomUUID(), kind: 'edit', title: '修改', sample: body,
      reason: '改动', nextStep: '核对', sources: [{ id, baseHash }] }, 'INVALID_PARAMS');
    assert.equal(await readFile(path, 'utf8'), raw);
  }
  const row = await call('submit_proposal', { binding, id: randomUUID(), kind: 'edit', title: '调整', sample: '合法改动',
    reason: '修改', nextStep: '复核', sources: [{ id, baseHash }] });
  const web = await webSession((await f.host.command('web-launch')).data.url);
  const response = await web('reviewProposal', { id: row.input.id, revision: row.revision, confirm: true, action: 'apply', body: '旧决定' });
  assert.equal((await response.json()).error.code, 'INVALID_PARAMS');
  assert.equal(await readFile(path, 'utf8'), raw);
  const updated = await call('update_note', { ...update, body: '已取消' });
  const retry = { ...row.input, binding, id: randomUUID(), sources: [{ id, baseHash: updated.contentHash }] };
  await call('submit_proposal', retry);
  assert.deepEqual((await call('list_proposals')).items.map(item => item.state), ['pending', 'superseded']);
  await call('submit_proposal', { ...retry, id: randomUUID() }, 'HASH_CONFLICT');
});

test('knowledge unusual YAML on a single old note leaves other notes usable', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  const old = '---\n2024: legacy\n---\n旧记录';
  const path = join(f.root, 'Vault A', '旧记录.md');
  await writeFile(path, old);
  await writeFile(join(f.root, 'Vault A', '新稿.md'), '---\nmc_kind: {x: 1}\n---\n新内容');
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  const { notes, binding } = await call('list_notes');
  assert.equal(notes.length, 2);
  assert.equal(notes.find(n => n.title === '旧记录').propertiesReadOnly, true);
  assert.equal(notes.find(n => n.title === '新稿').types.mc_kind, 'unsupported');
  await call('create_note', { binding, title: '快速记录', body: '追加内容' });
  assert.equal(await readFile(path, 'utf8'), old);
});

test('knowledge proposals require current sources, local consent and visibility of every linked note', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  const { binding } = await call('get_status');
  const source = await call('create_note', { binding, title: '访谈', body: '虚构访谈内容' });
  const work = await call('create_note', { binding, title: '作品', body: '虚构作品内容' });
  const input = { id: randomUUID(), kind: 'idea', round: 'r1', title: '样稿', reason: '来源核验', nextStep: '核对采访',
    sample: '虚构小样', sources: [{ id: source.id, baseHash: source.contentHash }], binding };
  await call('submit_proposal', { ...input, sources: [{ id: source.id, baseHash: work.contentHash }] }, 'HASH_CONFLICT');
  const row = await call('submit_proposal', input);
  assert.equal((await call('submit_proposal', input)).revision, row.revision);
  await call('submit_proposal', { ...input, sample: 'different' }, 'HASH_CONFLICT');
  const action = { id: row.input.id, revision: row.revision, action: 'project', confirm: true,
    targetId: work.id, targetHash: work.contentHash, decision: '未勾选不能保存' };
  await assert.rejects(f.call('reviewProposal', action), { code: 'OPERATION_DENIED' });
  const web = await webSession((await f.host.command('web-launch')).data.url);
  const review = async params => (await web('reviewProposal', params)).json();
  assert.equal((await review({ ...action, confirm: false })).error.code, 'HASH_CONFLICT');
  assert.equal((await review({ ...action, targetHash: source.contentHash })).error.code, 'HASH_CONFLICT');
  const approved = (await review(action)).data;
  assert.equal(approved.projectId, work.id);
  assert.equal(approved.decision, undefined);
  assert.equal((await review(action)).error.code, 'HASH_CONFLICT');
  await f.restart();
  assert.equal((await call('list_proposals', { round: 'r2' })).items[0].projectId, work.id);
  assert.equal((await f.host.command('rules', { name: 'Vault A', rules: 'read 访谈.md' })).error, undefined);
  assert.deepEqual((await call('list_proposals')).items, []);
  await call('submit_proposal', { ...input, binding: (await call('get_status')).binding }, 'WRITE_DISABLED');
});

test('knowledge concurrent patch and body save have one winner and a replayable change', async t => {
  const f = await fixture(t);
  const call = await vaultClient(t, f.path);
  await f.host.command('access', { name: 'Vault A', access: 'readWrite' });
  const initial = await call('get_status');
  const note = await call('create_note', { binding: initial.binding, title: '观察', body: '原文 #观察' });
  await f.host.command('rules', { name: 'Vault A', rules: 'write *\nfield mc_project' });
  const { binding, checkpoint } = await call('list_changes');
  const params = { binding, id: note.id, baseHash: note.contentHash };
  const writes = await Promise.allSettled([
    f.call('patchProperty', { ...params, name: 'mc_project', value: '虚构项目' }),
    f.call('updateNote', { ...params, body: '并发新内容 #观察' }),
  ]);
  assert.equal(writes.filter(result => result.status === 'fulfilled').length, 1);
  assert.equal(writes.find(result => result.status === 'rejected').reason.code, 'HASH_CONFLICT');
  const current = (await call('get_notes', { ids: [note.id] })).notes[0];
  if (current.fields.mc_project) {
    assert.equal(current.fields.mc_project, '虚构项目');
    assert.equal(current.body, '原文 #观察');
  } else assert.equal(current.body, '并发新内容 #观察');
  const delta = await call('list_changes', { cursor: checkpoint });
  assert.deepEqual(delta.changes, [{ id: note.id, kind: 'modified', contentHash: current.contentHash }]);
  assert.deepEqual((await call('list_changes', { cursor: checkpoint })).changes, delta.changes);
  assert.equal((await call('list_history', { id: note.id })).versions[0].source, 'mcp');
});

// Opt-in because the real rendering check needs the production UI bundle and Chromium.
if (process.env.MEMOCARD_KNOWLEDGE_WEB === '1') {
  test('knowledge Web review in isolated Swift HTTP and browser directory modes', async t => {
    const { cp } = await import('node:fs/promises');
    const { dirname } = await import('node:path');
    await cp(join(repository, 'apps/ui/dist'), join(dirname(executable), 'Web'), { recursive: true });
    const f = await fixture(t);
    const call = await vaultClient(t, f.path);
    const { verifyKnowledgeWeb } = await import('../../ui/test-support/knowledge-web.mjs');
    await verifyKnowledgeWeb({ f, call, output: join(repository, 'build/knowledge') });
  });
}

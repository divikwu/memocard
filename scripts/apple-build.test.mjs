import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFile, mkdir, mkdtemp, readdir, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, delimiter } from 'node:path';

async function fixture(t, script) {
  const root = await mkdtemp(join(tmpdir(), 'memocard-apple-build-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const bin = join(root, 'bin');
  await mkdir(bin);
  await mkdir(join(root, 'scripts'));
  await mkdir(join(root, 'home/.config/memocard'), { recursive: true });
  await mkdir(join(root, 'apps/apple/Tunnel'), { recursive: true });
  await writeFile(join(root, 'apps/apple/Tunnel/run-tunnel.sh'), '#!/bin/sh\n');
  await copyFile(new URL(script, import.meta.url), join(root, 'scripts', script));
  const trace = join(root, 'commands.log');
  for (const command of ['pnpm', 'rsync', 'python3', 'xcodebuild', 'swift', 'swiftc', 'lipo', 'codesign', 'openssl']) {
    await writeFile(join(bin, command), `#!/usr/bin/env node
import { appendFileSync, mkdirSync, writeFileSync, cpSync } from 'node:fs';
const command = ${JSON.stringify(command)};
appendFileSync(process.env.TEST_BUILD_TRACE, command + '\\n');
appendFileSync(process.env.TEST_BUILD_TRACE + '.jsonl', JSON.stringify({ command, args: process.argv.slice(2) }) + '\\n');
if (command === 'pnpm') {
  mkdirSync('apps/ui/dist', { recursive: true });
  writeFileSync('apps/ui/dist/index.html', 'fresh Web bundle');
}
if (command === 'rsync') {
  const args = process.argv.slice(2);
  cpSync(args.at(-2), args.at(-1), { recursive: true });
}
if (command === 'xcodebuild') {
  for (const dir of ['MacOS', 'Resources']) mkdirSync('build/service-apple/Build/Products/Release/MemoCardService.app/Contents/' + dir, { recursive: true });
}
if (command === 'swiftc') writeFileSync(process.argv[process.argv.indexOf('-o') + 1], 'compiled helper');
if (command === 'lipo') writeFileSync(process.argv[process.argv.indexOf('-output') + 1], 'universal helper');
if (command === 'codesign') {
  const extract = process.argv.find(arg => arg.startsWith('--extract-certificates='));
  if (extract) writeFileSync(extract.slice('--extract-certificates='.length) + '0', 'selected Xcode certificate');
  if (process.argv.includes('--extract-certificates')) throw new Error('Optional codesign arguments require =');
}
if (command === 'openssl') process.stdout.write('sha1 Fingerprint=' + Array(20).fill('AB').join(':') + '\\n');
if (command === 'swift') {
  mkdirSync('build/service-cli/release', { recursive: true });
  writeFileSync('build/service-cli/release/memocard', 'test CLI');
}
`, { mode: 0o755 });
  }
  const env = { ...process.env, HOME: join(root, 'home'), PATH: bin + delimiter + process.env.PATH, TEST_BUILD_TRACE: trace };
  delete env.MEMOCARD_USE_PREBUILT_UI;
  delete env.MEMOCARD_TEAM_ID;
  return {
    root,
    async bundle(text) {
      const path = join(root, 'apps/ui/dist/index.html');
      await mkdir(dirname(path), { recursive: true });
      await writeFile(path, text);
    },
    run(args, prebuilt = false, overrides = {}) {
      return spawnSync('bash', [join(root, 'scripts', script), ...args], {
        cwd: root, env: { ...env, ...(prebuilt ? { MEMOCARD_USE_PREBUILT_UI: '1' } : {}), ...overrides }, encoding: 'utf8', timeout: 20_000,
      });
    },
    commands: () => readFile(trace, 'utf8').then(text => text.trim().split('\n')),
    invocations: () => readFile(trace + '.jsonl', 'utf8').then(text => text.trim().split('\n').map(line => JSON.parse(line))),
    staged: () => readFile(join(root, 'apps/apple/Resources/Web/index.html'), 'utf8'),
  };
}

test('project verification rejects missing, changed, and retired schemes without rewriting them', async t => {
  const root = await mkdtemp(join(tmpdir(), 'memocard-project-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const generator = join(root, 'scripts/generate-project.py');
  await mkdir(dirname(generator));
  await copyFile(new URL('./generate-project.py', import.meta.url), generator);
  const run = (...args) => spawnSync('python3', [generator, ...args], { encoding: 'utf8' });
  const schemes = join(root, 'apps/apple/MemoCard.xcodeproj/xcshareddata/xcschemes');
  const ios = join(schemes, 'MemoCardiOS.xcscheme');
  const service = join(schemes, 'MemoCardService.xcscheme');
  const retired = join(schemes, 'MemoCardMac.xcscheme');
  assert.equal(run().status, 0);
  assert.deepEqual((await readdir(schemes)).sort(), ['MemoCardService.xcscheme', 'MemoCardiOS.xcscheme']);
  assert.equal(run('--check').status, 0);

  await writeFile(ios, 'stale iOS scheme');
  await rm(service);
  await writeFile(retired, 'retired Mac scheme');
  const stale = run('--check');
  assert.equal(stale.status, 1);
  for (const scheme of ['MemoCardiOS', 'MemoCardService', 'MemoCardMac']) {
    assert.ok(stale.stderr.includes(scheme + '.xcscheme'), stale.stderr);
  }
  assert.equal(await readFile(ios, 'utf8'), 'stale iOS scheme');
  await assert.rejects(readFile(service), { code: 'ENOENT' });
  assert.equal(await readFile(retired, 'utf8'), 'retired Mac scheme');

  assert.equal(run().status, 0);
  assert.equal(run('--check').status, 0);
});

test('service Release signing excludes injected debug entitlements without overriding its permissions', async t => {
  const f = await fixture(t, 'build-service.sh');
  await f.bundle('verified Web bundle');
  const result = f.run([], true);
  assert.equal(result.status, 0, result.stderr);
  const { args } = (await f.invocations()).find(invocation => invocation.command === 'xcodebuild');
  assert.equal(args[args.indexOf('-configuration') + 1], 'Release');
  assert.ok(args.includes('CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO'));
  assert.ok(!args.some(arg => arg.startsWith('CODE_SIGN_ENTITLEMENTS=')));
  assert.ok(!args.includes('CODE_SIGNING_ALLOWED=NO'));
});

test('service embeds both helper architectures and preserves the exact Xcode signing identity', async t => {
  const f = await fixture(t, 'build-service.sh');
  await f.bundle('verified Web bundle');
  await writeFile(join(f.root, 'home/.config/memocard/service-signing-team'), 'LOCALTEAM\n');
  const result = f.run([], true, { MEMOCARD_TEAM_ID: 'OVERRIDETEAM' });
  assert.equal(result.status, 0, result.stderr);
  const calls = await f.invocations();
  assert.ok(calls.find(c => c.command === 'xcodebuild').args.includes('DEVELOPMENT_TEAM=OVERRIDETEAM'));
  assert.deepEqual(calls.filter(c => c.command === 'swiftc').map(c => c.args[c.args.indexOf('-target') + 1]),
    ['arm64-apple-macos14.0', 'x86_64-apple-macos14.0']);
  const signatures = calls.filter(c => c.command === 'codesign' && c.args.includes('--sign'));
  assert.equal(signatures.length, 2);
  for (const c of signatures) assert.equal(c.args[c.args.indexOf('--sign') + 1], 'AB'.repeat(20));
  assert.ok(calls.some(c => c.command === 'codesign' && c.args.includes('--verify') && c.args.includes('--deep')));
  assert.equal(await readFile(join(f.root, 'build/local-service/MemoCardService.app/Contents/MacOS/MemoCardTunnel'), 'utf8'), 'universal helper');
});

test('service uses the saved local signing team when no environment override is set', async t => {
  const f = await fixture(t, 'build-service.sh');
  await f.bundle('verified Web bundle');
  await writeFile(join(f.root, 'home/.config/memocard/service-signing-team'), 'LOCALTEAM\n');
  const result = f.run([], true);
  assert.equal(result.status, 0, result.stderr);
  assert.ok((await f.invocations()).find(c => c.command === 'xcodebuild').args.includes('DEVELOPMENT_TEAM=LOCALTEAM'));
});

test('iOS builds using only native sources and resources', async t => {
  for (const prebuilt of [false, true]) {
    const f = await fixture(t, 'build-apple.sh');
    const result = f.run(['ios'], prebuilt);
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(await f.commands(), ['python3', 'xcodebuild']);
    await assert.rejects(f.staged(), { code: 'ENOENT' });
  }
});

test('the iOS builder rejects the retired desktop target before building', async t => {
  const f = await fixture(t, 'build-apple.sh');
  const result = f.run(['mac']);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /Usage: build-apple\.sh/);
  await assert.rejects(f.commands(), { code: 'ENOENT' });
});

for (const [name, script, args] of [['service', 'build-service.sh', []]]) {
  test(`${name} builds fresh Web resources by default`, async t => {
    const f = await fixture(t, script);
    await f.bundle('stale Web bundle');
    const result = f.run(args);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(await f.staged(), 'fresh Web bundle');
    assert.deepEqual((await f.commands()).slice(0, 4), ['pnpm', 'rsync', 'python3', 'xcodebuild']);
  });

  test(`${name} packages the existing bundle without compiling it again`, async t => {
    const f = await fixture(t, script);
    await f.bundle('verified Web bundle');
    const result = f.run(args, true);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(await f.staged(), 'verified Web bundle');
    assert.deepEqual((await f.commands()).slice(0, 3), ['rsync', 'python3', 'xcodebuild']);
    assert.ok(!(await f.commands()).includes('pnpm'));
  });

  test(`${name} rejects missing or empty prebuilt resources before native work`, async t => {
    const f = await fixture(t, script);
    for (const empty of [false, true]) {
      if (empty) await f.bundle('');
      const result = f.run(args, true);
      assert.equal(result.status, 1);
      assert.match(result.stderr, /requires a successful Web build/);
      await assert.rejects(f.commands(), { code: 'ENOENT' });
    }
  });
}

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fixture, reply, note, coverage } from './fixture.ts';
import { readConnectionFile, requestNative } from '../src/native-client.ts';
import { searchNotes, listTags } from '../src/vault-reads.ts';

function entry(config: Awaited<ReturnType<typeof fixture>>['config'], vaultId: string) {
  return { vaultId, name: 'Vault ' + vaultId, access: 'readOnly',
    connection: { ...config, vaultId, instanceId: 'instance-' + vaultId } };
}

test('merged cursors advance through interleaved short native pages without losing ties or emitting duplicates', async t => {
  const rows = { a: [9, 8, 6, 3], b: [10, 8, 7, 5, 4], c: [8, 5, 1] };
  const f = await fixture(t, (request, socket) => {
    const vaultId = request.vaultId as keyof typeof rows;
    if (request.operation === 'getStatus') return reply(socket, request, { vaultId, connected: true });
    const offset = Number(request.params.cursor ?? 0);
    const size = vaultId === 'a' ? 1 : 2;
    assert.equal(request.params.deleted, false);
    assert.equal(request.params.query, 'fixture');
    assert.equal(request.params.limit, 3);
    const notes = rows[vaultId].slice(offset, offset + size).map(n => ({
      ...note, id: String(n), body: vaultId + n, createdAt: new Date(n * 1000).toISOString(),
    }));
    const nextCursor = offset + size < rows[vaultId].length ? String(offset + size) : null;
    reply(socket, request, { notes, nextCursor, coverage: { ...coverage, indexedAt: new Date().toISOString() } });
  });
  const vaults = Object.keys(rows).map(id => entry(f.config, id));
  await f.write({ version: 2, vaults });
  const query = { query: 'fixture', limit: 3 };
  const actual = [];
  let cursor: string | undefined;
  do {
    const result = await searchNotes(f.path, { ...query, cursor });
    assert.ok(result.notes.length && result.notes.length <= 3);
    actual.push(...result.notes.map(n => n.body));
    assert.ok(actual.length <= 12);
    cursor = result.nextCursor ?? undefined;
  } while (cursor);
  assert.deepEqual(actual, ['b10', 'a9', 'a8', 'b8', 'c8', 'b7', 'a6', 'b5', 'c5', 'b4', 'a3', 'c1']);
  const subset = await searchNotes(f.path, { ...query, vaultIds: ['c', 'b'] });
  assert.deepEqual(subset.notes.map(n => n.body), ['b10', 'b8']);
  const continuation = { ...query, cursor: subset.nextCursor! };
  await assert.rejects(searchNotes(f.path, continuation), { code: 'STALE_CURSOR' });
  await assert.rejects(searchNotes(f.path, { ...query, cursor: 'multi:bad' }), { code: 'INVALID_CURSOR' });
  await assert.rejects(listTags(f.path, { vaultId: 'a', vaultIds: ['b'] }), { code: 'INVALID_ARGUMENT' });
  vaults[1].connection.instanceId = 'restarted';
  await f.write({ version: 2, vaults });
  await assert.rejects(searchNotes(f.path, { ...continuation, vaultIds: ['b', 'c'] }), { code: 'STALE_CURSOR' });
});

test('multi-vault credentials reject duplicate identities, mismatched routes, non-loopback hosts and ungranted writes', async t => {
  const f = await fixture(t, () => assert.fail('Invalid routes must not reach any host'));
  const a = entry(f.config, 'a'), b = entry(f.config, 'b');
  for (const vaults of [[], [a, a], [a, { ...b, connection: a.connection }],
    [a, { ...b, connection: { ...b.connection, host: 'example.com' } }], [{ ...a, access: 'unknown' }]]) {
    await f.write({ version: 2, vaults });
    await assert.rejects(readConnectionFile(f.path), { code: 'CONFIG_INVALID' });
  }
  await f.write({ version: 2, vaults: [a, b] });
  await assert.rejects(requestNative(f.path, 'createNote', { binding: { vaultId: 'a', instanceId: 'instance-a' } }), { code: 'WRITE_DISABLED' });
  await assert.rejects(requestNative(f.path, 'createNote', { binding: { vaultId: 'b', instanceId: 'instance-a' } }), { code: 'VAULT_CHANGED' });
  await assert.rejects(requestNative(f.path, 'getNote', {}), { code: 'VAULT_REQUIRED' });
  await assert.rejects(requestNative(f.path, 'getNote', { vaultId: 'c' }), { code: 'VAULT_NOT_FOUND' });
  assert.equal(f.requests.length, 0);
});

test('a cross-vault page never returns deleted notes or a result revoked while waiting for another vault', async t => {
  let revoke = false;
  const f = await fixture(t, async (request, socket) => {
    if (revoke && request.vaultId === 'b') await f.write(entry(f.config, 'b').connection);
    const row = !revoke && request.vaultId === 'a' ? { ...note, deletedAt: note.createdAt } : note;
    reply(socket, request, { notes: [row], coverage });
  });
  await f.write({ version: 2, vaults: [entry(f.config, 'a'), entry(f.config, 'b')] });
  await assert.rejects(searchNotes(f.path, {}), { code: 'PROTOCOL_ERROR' });
  revoke = true;
  await assert.rejects(searchNotes(f.path, {}), { code: 'VAULT_CHANGED' });
});

test('does not merge a previously connected vault after its live grant is revoked', async t => {
  const f = await fixture(t, (request, socket) => {
    if (request.operation === 'getStatus') return reply(socket, request, { connected: request.vaultId !== 'a', vaultId: request.vaultId });
    reply(socket, request, { notes: [note], tags: [{ name: 'private', count: 1 }], coverage });
  });
  await f.write({ version: 2, vaults: [entry(f.config, 'a'), entry(f.config, 'b')] });
  await assert.rejects(searchNotes(f.path, {}), { code: 'VAULT_CHANGED' });
  await assert.rejects(listTags(f.path, {}), { code: 'VAULT_CHANGED' });
});

test('large merged pages apply one byte budget and reject changes to a partially consumed page', async t => {
  let changed = false;
  const f = await fixture(t, (request, socket) => reply(socket, request, request.operation === 'getStatus'
    ? { connected: true, vaultId: request.vaultId } : { coverage, notes: [{
    ...note, body: 'x'.repeat(1100 * 1024), contentHash: changed ? 'changed' : note.contentHash,
  }] }));
  await f.write({ version: 2, vaults: [entry(f.config, 'a'), entry(f.config, 'b')] });
  const first = await searchNotes(f.path, {});
  assert.equal(first.notes.length, 1);
  assert.ok(first.nextCursor);
  const next = await searchNotes(f.path, { cursor: first.nextCursor });
  assert.equal(next.notes.length, 1);
  assert.equal(next.nextCursor, null);
  changed = true;
  await assert.rejects(searchNotes(f.path, { cursor: first.nextCursor }), { code: 'STALE_CURSOR' });
});

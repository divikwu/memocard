import { createHash } from 'node:crypto';
import { z } from 'zod';
import { BridgeFailure, bindingSchema, confirmReadScopes, readVaultConnections, requestFromConnection, writes, type VaultConnection } from './native-client.ts';

export const coverageSchema = z.object({
  complete: z.boolean(), indexed: z.number().int().nonnegative(),
  pending: z.number().int().nonnegative(), issues: z.number().int().nonnegative(),
  indexedAt: z.string().nullable().default(null),
});
export const baseNoteSchema = z.object({
  id: z.string(), title: z.string().optional(), body: z.string(), tags: z.array(z.string()),
  createdAt: z.string(), updatedAt: z.string(), deletedAt: z.string().optional(),
  contentHash: z.string(), relativePath: z.string(), sourceUrl: z.string(),
});
const vaultSchema = z.object({
  vaultId: z.string(), vaultName: z.string().nullable(), access: z.enum(['readOnly', 'readWrite']),
  connected: z.boolean(), binding: bindingSchema.optional(), coverage: coverageSchema.optional(), error: z.string().optional(),
});
export const vaultListSchema = z.object({ vaults: z.array(vaultSchema) });
const nativeTags = z.object({ tags: z.array(z.object({ name: z.string(), count: z.number().int().nonnegative() })), coverage: coverageSchema });
const nativePage = z.object({
  notes: z.array(baseNoteSchema), nextCursor: z.string().nullable().default(null), coverage: coverageSchema,
});
const activePage = nativePage.refine(page => (!page.nextCursor || page.notes.length > 0) &&
  page.notes.every(n => n.deletedAt === undefined && Number.isFinite(Date.parse(n.createdAt))));
const resultScope = { binding: bindingSchema.optional(), vaults: vaultListSchema.shape.vaults.optional() };
export const tagsSchema = nativeTags.extend(resultScope);
export const pageSchema = nativePage.extend({ ...resultScope, notes: z.array(baseNoteSchema.extend({
  vaultId: z.string().optional(), vaultName: z.string().optional(),
})) });
type Coverage = z.infer<typeof coverageSchema>;
type Vault = z.infer<typeof vaultSchema>;
type Page = z.infer<typeof nativePage>;
type Selection = { vaultId?: string; vaultIds?: string[] };
type Search = Selection & { limit?: number; cursor?: string };

function parse<T>(schema: z.ZodType<T>, data: unknown): T {
  const parsed = schema.safeParse(data);
  if (!parsed.success) throw new BridgeFailure('PROTOCOL_ERROR', 'Native response does not match the data contract.');
  return parsed.data;
}

function select(vaults: VaultConnection[], { vaultId, vaultIds }: Selection) {
  if (vaultId && vaultIds) throw new BridgeFailure('INVALID_ARGUMENT', 'Use either vaultId or vaultIds.');
  const ids = vaultId ? [vaultId] : vaultIds;
  if (!ids) return vaults;
  const targets = vaults.filter(v => ids.includes(v.vaultId));
  if (targets.length !== ids.length) throw new BridgeFailure('VAULT_NOT_FOUND', 'Use distinct authorized IDs from list_vaults.');
  return targets;
}

function offline(vault: VaultConnection, error: string): Vault {
  return { vaultId: vault.vaultId, vaultName: vault.name ?? null, access: vault.access ?? 'readOnly', connected: false, error };
}

// Only isolate failures local to one vault. Invalid requests, stale cursors,
// authorization errors and malformed replies must still fail the whole call.
const unavailable = new Set([
  'VAULT_UNAVAILABLE', 'VAULT_NOT_FOUND', 'VAULT_NOT_OPEN', 'VAULT_CHANGED',
  'INVALID_LOCAL_DATA', 'INVALID_VAULT', 'UNSUPPORTED_FORMAT', 'OVERLAPPING_VAULT', 'STORE_UNAVAILABLE',
  'IO_ERROR', 'COORDINATION_FAILED', 'SCAN_FAILED', 'FILE_PENDING', 'TIMEOUT', 'HOST_UNAVAILABLE',
]);

// No credentials or cached note data are returned for unavailable vaults.
async function readAll<T extends { coverage: Coverage }>(path: string, vaults: VaultConnection[],
  operation: string, schema: z.ZodType<T>, params: (i: number) => Record<string, unknown>) {
  const settled = await Promise.allSettled(vaults.map(async (vault, i): Promise<{ info: Vault; data?: T }> => {
    if (!vault.connection) return { info: offline(vault, 'VAULT_UNAVAILABLE') };
    try {
      const reply = await requestFromConnection(vault.connection, operation, params(i));
      const data = parse(schema, reply.data);
      return { data, info: { vaultId: vault.vaultId, vaultName: vault.name ?? null, binding: reply.binding,
        connected: true, access: vault.access ?? 'readOnly', coverage: data.coverage } };
    } catch (error) {
      if (vaults.length === 1 || !(error instanceof BridgeFailure) || !unavailable.has(error.code)) throw error;
      return { info: offline(vault, error.code) };
    }
  }));
  const results = settled.map(result => {
    if (result.status === 'rejected') throw result.reason;
    return result.value;
  });
  if (!results.some(r => r.data)) throw new BridgeFailure('VAULT_UNAVAILABLE', 'No selected vault is available.');
  if (vaults.length > 1) {
    // An earlier response may be waiting for a slower sibling when consent changes.
    await confirmReadScopes(path, vaults.map((v, i) => ({
      vaultId: v.vaultId, instanceId: v.connection?.instanceId, offline: !results[i].data,
    })));
  }
  return results;
}

export async function listVaults(path: string) {
  const status = z.object({ vaultName: z.string().nullable(), capabilities: z.array(z.string()), coverage: coverageSchema });
  const vaults = await readVaultConnections(path);
  const results = await readAll(path, vaults, 'getStatus', status, () => ({}));
  return { vaults: results.map(({ info, data }, index) => !data ? info : { ...info, vaultName: data.vaultName,
    access: vaults[index].access !== 'readOnly' && data.capabilities.some(op => writes.has(op)) ? 'readWrite' : 'readOnly' }) };
}

function aggregate(vaults: Vault[]) {
  const coverage: Coverage = { complete: true, indexed: 0, pending: 0, issues: 0, indexedAt: null };
  for (const { coverage: current } of vaults) {
    coverage.complete &&= current?.complete === true;
    coverage.indexed += current?.indexed ?? 0;
    coverage.pending += current?.pending ?? 0;
    coverage.issues += current?.issues ?? 1;
  }
  return { coverage, vaults };
}

export async function listTags(path: string, selection: Selection) {
  const vaults = select(await readVaultConnections(path), selection);
  const results = await readAll(path, vaults, 'listTags', nativeTags, () => ({}));
  if (results.length === 1) return { ...results[0].data!, binding: results[0].info.binding };
  const counts = new Map<string, number>();
  for (const { data } of results) {
    for (const tag of data?.tags ?? []) counts.set(tag.name, (counts.get(tag.name) ?? 0) + tag.count);
  }
  const tags = Array.from(counts.keys()).sort().map(name => ({ name, count: counts.get(name)! }));
  return { tags, ...aggregate(results.map(r => r.info)) };
}

const progressSchema = z.object({
  cursor: z.string().max(4096).optional(), skip: z.number().int().min(0).max(100), page: z.string().optional(),
});
const cursorSchema = z.object({ filters: z.string(), scope: z.string(), positions: z.array(progressSchema) });
const digest = (value: unknown) => createHash('sha256').update(JSON.stringify(value)).digest('base64url');
const stale = () => new BridgeFailure('STALE_CURSOR', 'Vaults or results changed. Restart the search.', true);
const prefix = 'multi:';
export const cursorLimit = 1024 * 1024;

function resume(cursor: string | undefined, filters: string, scope: string, count: number): z.infer<typeof progressSchema>[] {
  if (cursor === undefined) return Array.from({ length: count }, () => ({ skip: 0 }));
  let decoded;
  try {
    if (!cursor.startsWith(prefix)) throw new Error();
    decoded = cursorSchema.parse(JSON.parse(Buffer.from(cursor.slice(prefix.length), 'base64url').toString('utf8')));
  } catch { throw new BridgeFailure('INVALID_CURSOR', 'Invalid multi-vault cursor. Restart the search.'); }
  if (decoded.filters !== filters) throw new BridgeFailure('CURSOR_QUERY_MISMATCH', 'Search filters changed. Restart the search.');
  if (decoded.scope !== scope || decoded.positions.length !== count) throw stale();
  return decoded.positions;
}

function fingerprint(page: Page | undefined) {
  if (!page) return 'offline';
  const { complete, indexed, issues, pending } = page.coverage;
  return digest([page.notes.map(n => [n.id, n.createdAt, n.contentHash, n.relativePath]), page.nextCursor, complete, indexed, issues, pending]);
}

export async function searchNotes(path: string, params: Search) {
  const vaults = select(await readVaultConnections(path), params);
  const { vaultId, vaultIds, cursor, ...query } = params;
  const multi = vaults.length > 1;
  const filters = digest(query);
  const scope = digest(vaults.map(v => [v.vaultId, v.connection?.instanceId]));
  if (!multi && cursor?.startsWith(prefix)) throw stale();
  const positions = multi ? resume(cursor, filters, scope, vaults.length) : [{ cursor, skip: 0, page: undefined }];
  const results = await readAll(path, vaults, 'queryNotes', activePage, i => ({ ...query, cursor: positions[i].cursor }));
  for (const [i, { data }] of results.entries()) {
    const position = positions[i];
    if ((!data && position.cursor) || position.skip > (data?.notes.length ?? 0) || (position.page && position.page !== fingerprint(data))) throw stale();
  }
  if (!multi) return { ...results[0].data!, binding: results[0].info.binding };

  // Only advance a native cursor when its whole page has been emitted. Until
  // then, re-read that page and verify its fingerprint before skipping rows.
  const candidates = results.flatMap(({ data, info }, i) => (data?.notes ?? []).slice(positions[i].skip)
    .map(note => ({ i, note: { ...note, vaultId: info.vaultId, vaultName: info.vaultName! } })));
  candidates.sort((a, b) => Date.parse(b.note.createdAt) - Date.parse(a.note.createdAt) ||
    a.note.id.localeCompare(b.note.id) || a.note.vaultId.localeCompare(b.note.vaultId));
  const notes = [];
  let bytes = 2;
  for (const { i, note } of candidates) {
    bytes += Buffer.byteLength(JSON.stringify(note)) + 1;
    if (notes.length && bytes > 2 * 1024 * 1024) break;
    notes.push(note);
    const page = results[i].data!;
    positions[i].skip++;
    // The next unseen note of this vault could precede any remaining candidate.
    if (notes.length === (query.limit ?? 50) || (positions[i].skip === page.notes.length && page.nextCursor)) break;
  }
  let more = false;
  for (const [i, { data }] of results.entries()) {
    const position = positions[i];
    if (data && position.skip === data.notes.length && data.nextCursor) {
      positions[i] = { cursor: data.nextCursor, skip: 0 };
      more = true;
    } else {
      position.page = fingerprint(data);
      more ||= position.skip < (data?.notes.length ?? 0);
    }
  }
  const nextCursor = more ? prefix + Buffer.from(JSON.stringify({ filters, scope, positions })).toString('base64url') : null;
  if (nextCursor && nextCursor.length > cursorLimit) throw new BridgeFailure('RESPONSE_TOO_LARGE', 'Select fewer vaults per search.');
  return { notes, nextCursor, ...aggregate(results.map(r => r.info)) };
}

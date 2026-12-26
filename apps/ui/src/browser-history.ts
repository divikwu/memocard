import type { BrowserVaultStorage } from './browser-storage';
import { createId } from './uuid';
import { BrowserVaultError, canonicalId, sha256, parseObsidianNote, parseBrowserNote, type ParsedBrowserNote } from './browser-files';
import { renameSource } from './browser-transaction-files';
import type { StoredSelection } from './browser-storage';

export type Version = {
  version: string; id: string; path: string; timestamp: string; source: string; contentHash: string; nextHash: string; size: number;
};
const bytes = (text: string) => new TextEncoder().encode(text);

export async function recordVersion(storage: BrowserVaultStorage, scope: string, id: string, path: string,
  before: string | null, nextHash: string, source: string) {
  if (before === null) return;
  const raw = bytes(before);
  const contentHash = await sha256(raw);
  if (contentHash === nextHash) return;
  const entry = { version: createId(), id, path, source, timestamp: new Date().toISOString(), contentHash, nextHash, size: raw.length };
  const kept = [entry], prune: string[] = [];
  let size = entry.size, count = 1;
  for (const item of await storage.versions(scope)) {
    if ((item.id === id && count >= 20) || size + item.size > 48 * 1024 * 1024) prune.push(item.version);
    else { kept.push(item); size += item.size; if (item.id === id) count++; }
  }
  await storage.saveVersion(scope, kept, before, prune);
}

export async function browserHistory(
  op: string, params: Record<string, unknown>, snapshot: { parsed: ParsedBrowserNote[]; coverage: { complete: boolean } },
  selected: StoredSelection, compatible: boolean, storage: BrowserVaultStorage, scope: string, active: () => Promise<unknown>,
) {
  const id = canonicalId(params.id);
  const existing = snapshot.parsed.find(item => item.note.id === id && !item.note.deletedAt);
  if (!existing) throw new BrowserVaultError('NOTE_NOT_FOUND', '请重新打开笔记。');
  const versions = (await storage.versions(scope)).filter(v => v.id === id);
  await active();
  if (op === 'listHistory') return { versions };
  const entry = versions.find(v => v.version === params.version);
  const before = entry && await storage.original(scope, entry.version);
  if (!entry || before === undefined || await sha256(bytes(before)) !== entry.contentHash) {
    throw new BrowserVaultError('NOT_FOUND', '此版本已过期，请重新查看历史。');
  }
  const path = existing.note.relativePath;
  const current = await renameSource(selected.handle, path, compatible);
  if (current === null || existing.note.contentHash !== params.baseHash || await sha256(bytes(current)) !== params.baseHash) {
    throw new BrowserVaultError('HASH_CONFLICT', '当前笔记已有新内容，请重新核对差异。');
  }
  await active();
  if (op === 'getRevision') return { before, current };
  if (!snapshot.coverage.complete || params.confirm !== true) throw new BrowserVaultError('INVALID_PARAMS', '需完整读取笔记库并确认恢复。');
  const identity = { id, path, hash: entry.contentHash, createdAt: existing.identityCreatedAt };
  const restored = compatible ? await parseObsidianNote(bytes(before), path, selected.vaultId, identity, Date.now())
    : await parseBrowserNote(bytes(before), path, selected.vaultId);
  if (restored.note.id !== id || restored.note.deletedAt) throw new BrowserVaultError('HASH_CONFLICT', '笔记身份已变化。');
  const { commitSource, writeTransaction } = await import('./browser-rename');
  await commitSource(selected.handle, compatible, storage, scope, { path, before: current, after: before }, identity, active,
    () => writeTransaction(selected.handle, path, current, before, compatible, active), 'restore');
  return restored.note;
}

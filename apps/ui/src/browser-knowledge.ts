import type { Coverage } from '@memocard/contracts';
import type { ParsedBrowserNote } from './browser-files';
import { BrowserVaultError, sha256 } from './browser-file-io';
import { readableProperties } from './browser-card-previews';

export async function browserKnowledgePage(
  snapshot: { coverage: Coverage; parsed: ParsedBrowserNote[] }, binding: string, params: Record<string, unknown>,
) {
  const limit = Number(params.limit ?? 50);
  if (!Number.isInteger(limit) || limit < 1 || limit > 100) throw new BrowserVaultError('INVALID_PARAMS', '每页 1 到 100 条。');
  const sorted = snapshot.parsed.filter(item => !item.note.deletedAt).sort((a, b) => a.note.id.localeCompare(b.note.id));
  const signature = sorted.map(({ note }) => [note.id, note.contentHash, note.relativePath, note.updatedAt]);
  const stamp = await sha256(new TextEncoder().encode(JSON.stringify([binding, signature, snapshot.coverage.complete, limit, params.includeBody])));
  const offset = params.cursor ? Number(String(params.cursor).split(':')[1]) : 0;
  if (params.cursor && (params.cursor !== stamp + ':' + offset || !Number.isInteger(offset) || offset < 1 || offset >= sorted.length)) {
    throw new BrowserVaultError('STALE_CURSOR', '笔记已变化，请重新读取。');
  }
  const notes = sorted.slice(offset, offset + limit).map(item => {
    const { note } = item;
    const data = readableProperties(item);
    const properties = data?.properties ?? [];
    return {
      ...note, body: params.includeBody === true ? note.body : undefined, access: 'write',
      propertiesReadOnly: !data?.writable,
      fields: Object.fromEntries(properties.filter(item => item.type !== 'unsupported' && (params.includeBody === true || item.name !== 'mc_origins'))
        .map(item => [item.name, item.value])),
      types: Object.fromEntries(properties.map(item => [item.name, item.type])),
    };
  });
  const end = offset + notes.length;
  return { notes, coverage: snapshot.coverage, snapshot: stamp, nextCursor: end < sorted.length ? stamp + ':' + end : null };
}

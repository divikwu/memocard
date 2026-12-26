import { Document } from "yaml";
import type { PropertyType } from "@memocard/contracts";
import {
  BrowserVaultError, encodeBrowserNote, encodeLegacyEdit, encodeObsidianNote, fileAt, noteTitleOverride, parseBrowserNote,
  parseObsidianNote, readBytes, sha256, type BrowserFileHandle, type BrowserWritable, type ParsedBrowserNote,
} from "./browser-files";
import { decodeSource } from "./browser-transaction-files";
import { propertyDefinitionPath } from "./property-definitions";
import { commitSource, renameSource } from "./browser-rename";
import type { BrowserVaultStorage, StoredSelection } from "./browser-storage";
import type { Save } from "./browser-vault";

const now = () => new Date().toISOString();

// Loaded only after the draft is durable and both vault and index locks are held.
// Keep the source, its identity and its undo version on the same commit path.
export async function saveBrowserSource({
  selected, save, existing, parsed, path, compatible, storage, scope, active, requireBinding,
}: {
  selected: StoredSelection; save: Save; existing?: ParsedBrowserNote; parsed: ParsedBrowserNote[]; path: string;
  compatible: boolean; storage: BrowserVaultStorage; scope: string; active: () => Promise<void>; requireBinding: () => void;
}) {
  let file: BrowserFileHandle | undefined;
  try { file = await fileAt(selected.handle, path, compatible ? "vault" : "notes"); }
  catch (error) { if (!(error instanceof Error && error.name === "NotFoundError")) throw error; }
  if (file && !existing) throw new BrowserVaultError("HASH_CONFLICT", "目标文件已存在，原文未被覆盖。");
  if (!file && existing) throw new BrowserVaultError("NOTE_NOT_FOUND", "原文件已移除，不能从旧草稿自动恢复。");
  let frontmatter: Document;
  let original: ParsedBrowserNote | undefined;
  let before: string | null = null;
  if (file) {
    const bytes = await readBytes(file);
    before = decodeSource(bytes);
    if (await sha256(bytes) !== save.baseHash) throw new BrowserVaultError("HASH_CONFLICT", "文件已在其他位置修改，原文未被覆盖；草稿仍然保留。");
    original = compatible ? await parseObsidianNote(bytes, path, selected.vaultId, {
      id: save.id, path, hash: save.baseHash!, createdAt: existing!.identityCreatedAt,
    }, (await file.getFile()).lastModified) : await parseBrowserNote(bytes, path, selected.vaultId);
    if (original.note.id !== save.id || original.note.deletedAt) throw new BrowserVaultError("HASH_CONFLICT", "目标文件的身份或删除状态已改变。");
    frontmatter = original.frontmatter;
  } else {
    frontmatter = new Document({ id: save.id, createdAt: now() }, { schema: "yaml-1.1" });
  }
  if (!compatible && !original) frontmatter.set("updatedAt", now());
  const title = noteTitleOverride(save.title, original, path);
  let bytes = compatible ? encodeObsidianNote(original, save.body, title)
    : original ? encodeLegacyEdit(original, now(), save.body, title) : encodeBrowserNote(frontmatter, save.body, title);
  let definitionSource: string | null = null;
  if (!existing) {
    const { inheritedProperties, parsePropertyDefinitions } = await import('./property-definitions');
    const { readableProperties } = await import('./browser-card-previews');
    const { patchProperty } = await import('./patch-note-property');
    definitionSource = await renameSource(selected.handle, propertyDefinitionPath, compatible);
    let definitions;
    try { definitions = parsePropertyDefinitions(definitionSource ?? ''); }
    catch { throw new BrowserVaultError('INVALID_PROPERTY','属性定义配置无法读取，请检查 .memocard/property-definitions.json。'); }
    const all = parsed.filter(item => !item.note.deletedAt)
      .sort((a, b) => a.note.relativePath.localeCompare(b.note.relativePath))
      .flatMap(item => readableProperties(item)?.properties ?? []);
    let source = new TextDecoder().decode(bytes);
    for (const property of inheritedProperties(all, definitions)) {
      source = patchProperty(source, { name: property.name, type: property.type as PropertyType,
        value: property.value, options: property.options, create: true });
    }
    if (save.inheritedTags?.length) source = patchProperty(source, { name: 'tags', type: 'list', value: save.inheritedTags });
    bytes = new TextEncoder().encode(source);
  }
  if (bytes.length > 8 * 1024 * 1024) throw new BrowserVaultError('NOTE_TOO_LARGE','单条 Markdown 最大支持 8 MiB。');
  const identity = { id: save.id, path, hash: await sha256(bytes), createdAt: existing?.identityCreatedAt ?? now() };
  const saved = compatible ? await parseObsidianNote(bytes, path, selected.vaultId, identity, Date.now()) : await parseBrowserNote(bytes, path, selected.vaultId);
  const newlyCreated = !file;
  await active();
  file ??= await fileAt(selected.handle, path, compatible ? "vault" : "notes", true);
  let stream: BrowserWritable | undefined;
  try {
    const change = { path, before, after: decodeSource(bytes) };
    await commitSource(selected.handle, compatible, storage, scope, change, identity, active, async () => {
      try {
        stream = await file.createWritable({ mode: "exclusive" });
        const verify = async () => {
          await active();
          const current = await fileAt(selected.handle, path, compatible ? "vault" : "notes");
          if (!await current.isSameEntry(file!)) throw new BrowserVaultError("HASH_CONFLICT", "文件路径已被外部修改，草稿仍然保留。");
          const source = await readBytes(current);
          if (newlyCreated ? source.byteLength !== 0 : await sha256(source) !== save.baseHash) {
            throw new BrowserVaultError("HASH_CONFLICT", "文件已在其他位置修改，原文未被覆盖；草稿仍然保留。");
          }
          if (newlyCreated) {
            if (await renameSource(selected.handle, propertyDefinitionPath, compatible) !== definitionSource) throw new BrowserVaultError('HASH_CONFLICT','属性定义已修改，请重新保存。');
          }
          requireBinding();
        };
        await verify();
        await stream.write(bytes);
        // The browser stages writes until close. It offers no OS-wide compare-and-swap;
        // external editors can still change the file in the final check/close interval.
        await verify();
        await stream.close();
        stream = undefined;
      } catch (error) { await stream?.abort().catch(() => undefined); stream = undefined; throw error; }
    });
  } catch (error) {
    await stream?.abort().catch(() => undefined);
    if (newlyCreated) {
      // Remove only our still-empty placeholder, never a file another editor filled.
      try {
        const current = await fileAt(selected.handle, path, compatible ? "vault" : "notes");
        if (await current.isSameEntry(file) && (await current.getFile()).size === 0) {
          let directory = selected.handle;
          const parts = path.split("/");
          for (const part of parts.slice(0, -1)) directory = await directory.getDirectoryHandle(part);
          await directory.removeEntry(parts.at(-1)!);
        }
      } catch { /* Preserve recovery evidence when cleanup is uncertain. */ }
    }
    throw error;
  }
  return saved;
}

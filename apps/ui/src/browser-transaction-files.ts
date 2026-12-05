import { fileAt, readBytes, type BrowserDirectoryHandle } from './browser-file-io';
import { trashFile } from './browser-trash-files';
import { propertyDefinitionPath } from './property-definitions';

export const decodeSource = (bytes: Uint8Array) => new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes);
export async function transactionFile(root:BrowserDirectoryHandle, path:string, compatible:boolean, create = false) {
  if (path.startsWith('.memocard/trash/')) return trashFile(root,path.slice('.memocard/trash/'.length),create);
  if (path === propertyDefinitionPath) return (await root.getDirectoryHandle('.memocard',{create})).getFileHandle('property-definitions.json',{create});
  if (path === '.memocard/pins.json') return (await root.getDirectoryHandle('.memocard',{create})).getFileHandle('pins.json',{create});
  return fileAt(root,path,compatible ? 'vault' : 'notes',create);
}
export async function renameSource(root: BrowserDirectoryHandle, path: string, compatible: boolean, exactName = false): Promise<string | null> {
  if (exactName) {
    const parts = path.split('/');
    let parent = root;
    for (const part of parts.slice(0, -1)) parent = await parent.getDirectoryHandle(part);
    let found = false;
    for await (const [name] of parent.entries()) if (name === parts.at(-1)) { found = true; break; }
    if (!found) return null;
  }
  try { return decodeSource(await readBytes(await transactionFile(root,path,compatible))); }
  catch (error) { if (error instanceof Error && error.name === 'NotFoundError') return null; throw error; }
}

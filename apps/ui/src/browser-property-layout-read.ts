import type { PropertyLayout, PropertyLayoutPreferences } from '@memocard/contracts';
import { BrowserVaultError, readBytes, sha256, type BrowserDirectoryHandle } from './browser-file-io';
import { parsePropertyLayout } from './property-layout';

export async function readPropertyLayoutBytes(root:BrowserDirectoryHandle) {
  try { return await readBytes(await (await root.getDirectoryHandle('.memocard')).getFileHandle('property-layout.json')); }
  catch (error) { if (error instanceof Error && error.name === 'NotFoundError') return new Uint8Array(); throw error; }
}

export async function readPropertyLayout(root:BrowserDirectoryHandle, active:()=>Promise<unknown>):Promise<PropertyLayout> {
  await active();
  const before = await readPropertyLayoutBytes(root), contentHash = await sha256(before);
  let current:PropertyLayoutPreferences;
  try { current = parsePropertyLayout(new TextDecoder('utf-8',{fatal:true}).decode(before)); }
  catch { throw new BrowserVaultError('INVALID_PROPERTY_LAYOUT','属性布局配置无法读取，请检查 .memocard/property-layout.json。'); }
  await active();
  return {...current,contentHash};
}

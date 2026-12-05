import type { PropertyLayout, PropertyLayoutPreferences } from '@memocard/contracts';
import { BrowserVaultError, sha256, type BrowserDirectoryHandle } from './browser-files';
import { readPropertyLayout, readPropertyLayoutBytes } from './browser-property-layout-read';
import { validatePropertyLayout } from './property-layout';

export async function propertyLayoutOperation(operation:string, params:Record<string,unknown>, root:BrowserDirectoryHandle, active:()=>Promise<unknown>):Promise<PropertyLayout> {
  const layout = await readPropertyLayout(root,active);
  if (operation === 'getPropertyLayout') return layout;
  const {contentHash,...current} = layout;
  let next:PropertyLayoutPreferences;
  try { next = validatePropertyLayout({order:params.order,visibility:params.visibility}); }
  catch { throw new BrowserVaultError('INVALID_PROPERTY_LAYOUT','属性布局设置无效。'); }
  if (contentHash !== params.baseHash) throw new BrowserVaultError('HASH_CONFLICT','属性布局已在其他位置修改，请重新打开后重试。',true);
  if (JSON.stringify(current) === JSON.stringify(next)) return {...current,contentHash};
  const bytes = new TextEncoder().encode(JSON.stringify(next));
  const directory = await root.getDirectoryHandle('.memocard',{create:true});
  const file = await directory.getFileHandle('property-layout.json',{create:true});
  const stream = await file.createWritable({mode:'exclusive'});
  try {
    const verify = async () => {
      await active();
      const currentDirectory = await root.getDirectoryHandle('.memocard');
      if (!await currentDirectory.isSameEntry(directory) || !await (await currentDirectory.getFileHandle('property-layout.json')).isSameEntry(file)
        || await sha256(await readPropertyLayoutBytes(root)) !== contentHash) throw new BrowserVaultError('HASH_CONFLICT','属性布局已在其他位置修改，请重新打开后重试。',true);
    };
    await verify(); await stream.write(bytes); await verify(); await stream.close();
  } catch (error) { await stream.abort().catch(() => undefined); throw error; }
  return {...next,contentHash:await sha256(bytes)};
}

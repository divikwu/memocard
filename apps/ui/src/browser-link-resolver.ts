import type { BrowserDirectoryHandle, ParsedBrowserNote } from "./browser-files";
import { BrowserVaultError } from "./browser-file-io";
import { linkCandidates } from "./link-candidates";
import type { ResolvedLink } from "./vault-links";

export async function browserLinkResolver(root: BrowserDirectoryHandle, parsed: ParsedBrowserNote[]) {
  const paths = parsed.map(item => item.note.relativePath);
  const walk = async (directory: BrowserDirectoryHandle, parent = ""): Promise<void> => {
    for await (const [name, child] of directory.entries()) {
      if (name.startsWith(".")) continue;
      const path = parent + name;
      if (child.kind === "directory") await walk(child, path + "/");
      else if (/\.(png|jpe?g|webp|gif|heic|heif|dng)$/i.test(path)) paths.push(path);
    }
  };
  await walk(root);
  return (target: string, sourcePath: string, wiki: boolean): ResolvedLink => {
    const matches = linkCandidates(target, sourcePath, paths, wiki);
    if (matches.length !== 1) throw new BrowserVaultError(matches.length ? "AMBIGUOUS_LINK" : "LINK_NOT_FOUND", matches.length ? "链接匹配多份文件，请使用完整路径。" : "找不到链接目标。");
    const note = parsed.find(item => item.note.relativePath === matches[0])?.note;
    return note ? { kind: "note", id: note.id, path: matches[0] } : { kind: "image", path: matches[0] };
  };
}

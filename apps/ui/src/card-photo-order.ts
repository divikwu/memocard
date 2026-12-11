import type { Note } from "@memocard/contracts";
import { imageSource } from "./vault-links";

export function cardPhotoSources({ photoOrder, relativePath }: Pick<Note, "photoOrder" | "relativePath">): string[] {
  const sources: string[] = [];
  for (const id of photoOrder ?? []) {
    const raw = id.slice(id.indexOf(":") + 1);
    const wiki = raw.startsWith("memocard-wiki://entry?");
    // Foundation encodes wiki targets as URL query items, where "+" is literal.
    const target = wiki ? new URLSearchParams(raw.slice(raw.indexOf("?") + 1).replaceAll("+", "%2B")).get("target") : raw;
    const source = target && imageSource(target, relativePath, wiki);
    if (source) sources.push(source);
  }
  return sources;
}

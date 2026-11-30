export type DirectoryTag = { name: string; count: number };

const compareSortKeys = new Intl.Collator("en", {numeric: true, sensitivity: "accent"}).compare;

export function groupDirectoryTags(tags: DirectoryTag[], getSortKey?: (name: string) => string) {
  const sorted = tags.map(tag => ({tag, key: getSortKey?.(tag.name) ?? tag.name}));
  sorted.sort((a, b) => (getSortKey ? compareSortKeys(a.key, b.key) : 0) || a.tag.name.localeCompare(b.tag.name));
  const grouped = new Map<string, DirectoryTag[]>();
  for (const {tag, key} of sorted) {
    const initial = key.normalize("NFD").charAt(0).toUpperCase();
    const group = /^[0-9A-Z]$/.test(initial) ? initial : "其他";
    const entries = grouped.get(group);
    if (entries) entries.push(tag);
    else grouped.set(group, [tag]);
  }
  return [...grouped].sort(([a], [b]) => a === "其他" ? 1 : b === "其他" ? -1 : a.localeCompare(b));
}

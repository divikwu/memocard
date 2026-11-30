import { useMemo } from "react";
import { useTagPreferences } from "../../src/hooks/use-tag-preferences";
import { tagSearchKeys, tagSearchRank } from "../../src/tag-search";
import type { NoteCollectionFiltersProps } from "./NoteCollectionFilters";

export function useFilterTags({ tags, vaultId, activeTags, quickFilters }: NoteCollectionFiltersProps, query: string) {
  const { preferences } = useTagPreferences(vaultId);
  const directory = useMemo(() => {
    const known = new Set(tags.map(tag => tag.name));
    const unused = [...new Set([...activeTags, ...(quickFilters.length ? [] : Object.keys(preferences.labels ?? {}))])].filter(name => !known.has(name));
    return [...tags, ...unused.map(name => ({ name, count: 0 }))];
  }, [tags, activeTags, preferences.labels, quickFilters.length]);
  const keys = useMemo(() => new Map(directory.map(tag => [tag.name, tagSearchKeys(tag.name)])), [directory]);
  const rank = tagSearchRank(query);
  const matchingTags = directory.filter(tag => rank(keys.get(tag.name)!) >= 0);
  return { matchingTags, keys, icons: preferences.icons };
}

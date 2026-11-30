import { useState } from "react";
import { useIOSSurface, type NativeAction } from "../../src/ios-native";
import type { NoteCollectionFiltersProps } from "../business/NoteCollectionFilters";
import { groupDirectoryTags } from "../business/group-directory-tags";
import { workspaceFilters } from "../business/navigation-model";
import { useFilterTags } from "../business/use-filter-tags";

export default function IOSCollectionFilters(props: NoteCollectionFiltersProps & { onClose: () => void }) {
  const { activeTags, quickFilters, filterCounts, disabled, tagsLoading, onChange } = props;
  const [query, setQuery] = useState("");
  const { matchingTags, keys, icons } = useFilterTags(props, query);
  const typeIcons = { untagged: "hash", images: "image", links: "link" };
  const types: NativeAction[] = [
    { id: "all", title: "全部类型", icon: "layers", selected: !quickFilters.length, disabled },
    ...workspaceFilters.map(({ id, label }) => ({
      id, title: label, icon: typeIcons[id], selected: quickFilters.includes(id), badge: filterCounts?.[id], disabled,
    })),
  ];
  const groups = tagsLoading ? [] : groupDirectoryTags(matchingTags, name => keys.get(name)!.sortKey);
  useIOSSurface("collection-filters", {
    kind: "list", title: "筛选笔记", presented: true, loading: tagsLoading,
    primary: { id: "clear", title: "清除筛选", disabled: disabled || !activeTags.length && !quickFilters.length },
    sections: [
      { id: "types", title: "类型", actions: types },
      { id: "tags", title: "标签", fields: [{ id: "query", title: "搜索标签", value: query }],
        message: !tagsLoading && !groups.length ? query.trim() ? "没有匹配的标签" : "暂无标签" : undefined },
      ...groups.map(([initial, tags]) => ({
        id: `group:${initial}`, title: initial, actions: tags.map(({ name, count }) => {
          const glyph = icons[name];
          return { id: `tag:${name}`, title: name, badge: count, selected: activeTags.includes(name), disabled,
            icon: glyph?.startsWith("icon:") ? glyph.slice(5) : "hash", emoji: glyph?.startsWith("icon:") ? undefined : glyph };
        }),
      })),
    ],
  }, (action, value) => {
    if (action === "close") { props.onClose(); return; }
    if (action === "query") { setQuery(value ?? ""); return; }
    if (disabled) return;
    if (action === "clear") { setQuery(""); onChange([], []); }
    else if (action === "all") onChange(activeTags, []);
    else if (action.startsWith("tag:")) {
      const name = action.slice(4);
      onChange(activeTags.includes(name) ? activeTags.filter(tag => tag !== name) : [...activeTags, name], quickFilters);
    } else {
      const filter = workspaceFilters.find(item => item.id === action);
      if (filter) onChange(activeTags, [filter.id]);
    }
  });
  return null;
}

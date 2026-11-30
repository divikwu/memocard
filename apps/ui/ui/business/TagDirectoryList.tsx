import { useMemo, type ReactNode } from "react";
import { Button } from "../components/button";
import { groupDirectoryTags, type DirectoryTag } from "./group-directory-tags";
import "./TagDirectoryList.css";

export type { DirectoryTag } from "./group-directory-tags";

export function TagDirectoryList({ tags, renderTag, className = "", getSortKey }: {
  className?: string; tags: DirectoryTag[]; renderTag: (tag: DirectoryTag, initial: string) => ReactNode;
  getSortKey?: (name: string) => string;
}) {
  const groups = useMemo(() => groupDirectoryTags(tags, getSortKey), [getSortKey, tags]);
  return <div className={`ui-tag-directory-groups ${className}`}>
    {groups.map(([initial, entries]) => <div key={initial} className="ui-tag-directory-group">
      <h2>{initial}</h2>
      <ul role="list" aria-label={initial}>
        {entries.map(tag => <li key={tag.name} data-tag={encodeURIComponent(tag.name)}>{renderTag(tag, initial)}</li>)}
      </ul>
    </div>)}
  </div>;
}

export function TagDirectoryChip({ tag, icon, disabled, onSelect }: {
  tag: DirectoryTag; icon: ReactNode; disabled?: boolean; onSelect: () => void;
}) {
  return <Button variant="secondary" className="ui-tag-directory-chip" data-tag-path={tag.name} aria-label={`查看标签 ${tag.name} 的笔记`}
    aria-description={`${tag.count} 条笔记`} disabled={disabled} onClick={onSelect}>
    {icon}
    <span className="ui-tag-directory-chip-name" title={tag.name}>{tag.name}</span>
    <span className="ui-tag-directory-chip-count" aria-hidden="true">{tag.count}</span>
  </Button>;
}

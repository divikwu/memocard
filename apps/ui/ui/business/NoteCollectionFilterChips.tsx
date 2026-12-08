import type { ReactNode } from "react";
import { Button } from "../components/button";
import { SidebarIcon } from "./sidebar-icons";
import { workspaceFilters } from "./navigation-model";
import type { NoteCollectionFiltersProps } from "./NoteCollectionFilters";

export function NoteTypeFilters({ activeTags, quickFilters, filterCounts, disabled, onChange }: Pick<NoteCollectionFiltersProps, "activeTags" | "quickFilters" | "filterCounts" | "disabled" | "onChange">) {
  return <div role="group" aria-label="类型" className="flex flex-wrap gap-2">
    <FilterChip label="全部类型" icon={<SidebarIcon name="layers" />} selected={quickFilters.length === 0} disabled={disabled} onSelect={() => onChange(activeTags, [])} />
    {workspaceFilters.map(filter => <FilterChip key={filter.id} label={filter.label} icon={<SidebarIcon name={filter.icon} />} count={filterCounts?.[filter.id]}
      description={filterCounts ? `全库 ${filterCounts[filter.id]} 条笔记` : undefined} selected={quickFilters.includes(filter.id)} disabled={disabled}
      onSelect={() => onChange(activeTags, [filter.id])} />)}
  </div>;
}

export function FilterChip({ label, icon, count, ariaLabel = label, description, selected, disabled, onSelect }: {
  label: string; icon: ReactNode; count?: number; ariaLabel?: string; description?: string;
  selected: boolean; disabled?: boolean; onSelect: () => void;
}) {
  return <Button variant="secondary" className="group/filter-chip relative min-w-0 max-w-full bg-clip-border font-normal aria-pressed:bg-surface enabled:aria-pressed:bg-none
    after:pointer-events-none after:absolute after:-inset-px after:rounded-[inherit] after:border-tint-hover aria-pressed:after:border enabled:aria-pressed:hover:after:shadow-[inset_0_0_0_0.5px_var(--color-tint-hover)]"
    aria-label={ariaLabel} aria-description={description} aria-pressed={selected} disabled={disabled} onClick={onSelect}>
    <span className="flex shrink-0 items-center text-icon-secondary group-aria-pressed/filter-chip:text-icon-primary">{icon}</span>
    <span className="truncate group-aria-pressed/filter-chip:font-bold after:block after:h-0 after:overflow-hidden after:font-bold after:content-[attr(title)]" title={label}>{label}</span>
    {count !== undefined && <span className="shrink-0 text-secondary tabular-nums" aria-hidden="true">{count}</span>}
  </Button>;
}

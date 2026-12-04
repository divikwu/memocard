import type { ComponentProps, ReactNode } from "react";
import { Collapsible, CollapsiblePanel, CollapsibleTrigger } from "@ui-sdk/react/collapsible";
import { renderElement, type RenderProp } from "@ui-sdk/react/primitive";
import { SidebarMenuButton, SidebarMenuItem, SidebarMenuSubButton, SidebarMenuSubItem } from "../components/sidebar";
import { Button } from "../components/button";
import { cn } from "../lib/utils";
import { SidebarIcon } from "./sidebar-icons";
import "./sidebar.css";

export type SidebarTreeItemProps = {
  label: string;
  className?: string;
  icon: ReactNode;
  buttonProps: ComponentProps<"button"> & { "data-ui-tooltip"?: string };
  isActive: boolean;
  nested?: boolean;
  defaultOpen?: boolean;
  toggleLabel?: string;
  accessories?: ReactNode;
  children?: ReactNode;
};

export function TreeRow({ render, className, ...props }: (React.ComponentProps<"div"> & { render?: RenderProp })) {
  return renderElement("div", { ...props, className: cn("min-h-element-sm rounded-element", className) }, render);
}

export function TreeToggleButton({ className, ...props }: ComponentProps<typeof Button>) {
  return <Button type="button" variant="ghost" size="icon-xs" className={cn("ui-tree-toggle", className)} {...props}>
    <SidebarIcon name="right" className="transition-transform duration-fast ease-standard" />
  </Button>;
}

export function TreeMoreButton({ className, ...props }: ComponentProps<typeof Button>) {
  return <Button type="button" variant="ghost" size="icon-xs" className={cn("ui-tree-more", className)} {...props}>
    <SidebarIcon name="more" className="size-3" />
  </Button>;
}

export function SidebarTreeItem({ label, className, icon, buttonProps, isActive, nested = false, defaultOpen = true, toggleLabel, accessories, children }: SidebarTreeItemProps) {
  const Item = nested ? SidebarMenuSubItem : SidebarMenuItem;
  const MenuButton = nested ? SidebarMenuSubButton : SidebarMenuButton;
  const { className: buttonClassName, ...button } = buttonProps;
  return <Item className="w-full min-w-0">
    <Collapsible defaultOpen={defaultOpen} className="w-full min-w-0">
      <TreeRow className={cn("ui-sidebar-tree-row group/tree-row relative min-w-0", className)}>
        <MenuButton isActive={isActive} aria-current={isActive ? "page" : undefined} className={cn("ui-sidebar-row w-full translate-x-0", buttonClassName)} render={<button type="button" {...button} />}>
          <span aria-hidden="true" className={cn("ui-sidebar-row-icon flex size-4 shrink-0 items-center justify-center", children && "ui-sidebar-branch-icon", typeof icon === "string" && "ui-sidebar-emoji")}>{icon}</span>
          <span className="min-w-0 flex-1 truncate">{label}</span>
        </MenuButton>
        {children && <CollapsibleTrigger render={<TreeToggleButton className="ui-sidebar-tree-toggle" aria-label={toggleLabel ?? `展开或收起 ${label}`} disabled={button.disabled} />} />}
        <div className="ui-sidebar-row-actions absolute inset-y-0 right-1 flex items-center gap-0.5">
          {accessories}
        </div>
      </TreeRow>
      {children && <CollapsiblePanel className="ui-sidebar-tree-panel">{children}</CollapsiblePanel>}
    </Collapsible>
  </Item>;
}

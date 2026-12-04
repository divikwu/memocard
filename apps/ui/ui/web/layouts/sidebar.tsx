import { Suspense } from "react";
import { recoverableLazy } from "../../components/recoverable-lazy";
import { SidebarTrigger } from "../../components/sidebar";
import { Separator } from "../../components/separator";
import type { LayoutAdapter, NavigationControlsProps } from "../appearance/contracts";

function SidebarNavigationControls(p: NavigationControlsProps) {
  const inHeading = !p.native && !p.mobile && !p.detail && (p.view === "notes" || p.view === "tags");
  const control = p.mobile ? <SidebarTrigger className="web-header-icon" /> : <span className="ui-sidebar-brand-header web-sidebar-logo"><img src="./favicon.png" alt="" draggable={false} className="ui-sidebar-logo" /><SidebarTrigger className="web-header-icon ui-sidebar-logo-trigger" /></span>;
  if (p.position === "collection") return inHeading && !p.sidebarOpen ? control : null;
  return <>
    {!inHeading && (p.mobile ? !p.detail : !p.sidebarOpen) && control}
    {(p.mobile || p.detail) && !p.mobile && !p.sidebarOpen && <Separator orientation="vertical" className="web-header-separator" />}
  </>;
}

const AppSidebar = recoverableLazy(() => import("../../business/sidebar").then(module => ({ default: module.AppSidebar })), "侧边栏");

const SideNavigation: NonNullable<LayoutAdapter["SideNavigation"]> = props => (
  <Suspense fallback={<div aria-hidden="true" className="hidden w-(--sidebar-width) shrink-0 md:block" />}>
    <AppSidebar {...props} />
  </Suspense>
);

export const sidebarLayout: LayoutAdapter = { SideNavigation, NavigationControls: SidebarNavigationControls };

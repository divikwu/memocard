import type { ReactNode } from "react";
import drawer from "../../../apple/Resources/Assets.xcassets/EmptyDrawer.imageset/art.png";
import loupe from "../../../apple/Resources/Assets.xcassets/EmptyLoupe.imageset/art.png";
import plug from "../../../apple/Resources/Assets.xcassets/EmptyPlug.imageset/art.png";
import rail from "../../../apple/Resources/Assets.xcassets/EmptyRail.imageset/art.png";
import "./MobileEmptyState.css";

const illustrations = { drawer, loupe, plug, rail };

export default function MobileEmptyCard({ kind, title, description, children, footer, role }: {
  kind: keyof typeof illustrations;
  title: string;
  description: string;
  children?: ReactNode;
  footer?: string;
  role?: "status";
}) {
  return <div className="ui-mobile-empty" role={role}>
    <div className="ui-mobile-empty-header">
      <img src={illustrations[kind]} alt="" width={144} height={115} className="aspect-[5/4] h-auto max-w-full" />
      <h2>{title}</h2>
      <p>{description}</p>
    </div>
    {children && <div className="ui-mobile-empty-actions">{children}</div>}
    {footer && <p className="ui-mobile-empty-footer">{footer}</p>}
  </div>;
}

import { Toast, ToastAction, ToastClose, ToastDescription, ToastRegion, ToastTitle } from "@ui-sdk/react/toast";
import type { Toaster } from "@ui-sdk/core/toast";
import type { ReactNode } from "react";
import { HugeiconsIcon } from "@hugeicons/react";
import Cancel01Icon from "@hugeicons/core-free-icons/Cancel01Icon";
import { Button } from "./button";
import { useThemeScopeProps } from "./theme-scope";
import { cn } from "../lib/utils";
import "./toast.css";

export default function ToastViewport({ toaster }: { toaster: Toaster<ReactNode> }) {
  const scope = useThemeScopeProps();
  return (
    <ToastRegion {...scope} toaster={toaster} maxVisible={1} data-slot="toast-viewport" aria-label="通知" className={cn(scope.className, "ui-toast-viewport")}>
      {item => {
        const action = item.action && <ToastAction data-slot="toast-action" render={<Button variant="outline" size="sm" />} />;
        return <Toast data-slot="toast" className="ui-toast">
          <div data-slot="toast-content" className="ui-toast-content">
            <div className="ui-toast-message">
              <ToastTitle data-slot="toast-title" />
              {item.description && <ToastDescription data-slot="toast-description" />}
            </div>
            {item.cancel ? <div className="ui-toast-actions">
              {action}
              <ToastClose action={item.cancel.onCancel} render={<Button variant="ghost" size="sm" />}>{item.cancel.label}</ToastClose>
            </div> : action}
            <ToastClose data-slot="toast-close" aria-label="关闭提醒" render={<Button variant="ghost" size="icon-sm" />}>
              <HugeiconsIcon icon={Cancel01Icon} aria-hidden="true" />
            </ToastClose>
          </div>
        </Toast>;
      }}
    </ToastRegion>
  );
}

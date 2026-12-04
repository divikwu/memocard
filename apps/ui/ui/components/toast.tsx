import { createToaster } from "@ui-sdk/core/toast";
import { createContext, lazy, Suspense, useContext, useState, useSyncExternalStore, type ReactNode } from "react";

const ToastViewport = lazy(() => import("./ToastViewport"));
const ToastContext = createContext<ReturnType<typeof createToaster<ReactNode>> | null>(null);

export function useToastManager() {
  const toaster = useContext(ToastContext);
  if (!toaster) throw new Error("A toast needs a Toaster.");
  return toaster;
}

export function Toaster({ children, duration }: { children?: ReactNode; duration?: number }) {
  const [toaster] = useState(() => createToaster<ReactNode>({ duration }));
  const hasToasts = useSyncExternalStore(toaster.subscribe, () => toaster.toasts().length > 0, () => false);
  return <ToastContext.Provider value={toaster}>
    {children}
    {hasToasts && <Suspense fallback={null}><ToastViewport toaster={toaster} /></Suspense>}
  </ToastContext.Provider>;
}

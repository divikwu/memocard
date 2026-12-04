import { useEffect, useRef } from "react";
import { Toaster, useToastManager } from "../components/toast";

type DraftReminderProps = {
  active: boolean;
  count: number;
  onOpen: () => void;
  onDismiss: () => void;
};

function DraftReminderNotice({ active, count, onOpen, onDismiss }: DraftReminderProps) {
  const toast = useToastManager();
  const toastId = useRef<string | null | undefined>(undefined);
  useEffect(() => {
    if (!active) {
      if (toastId.current) toast.dismiss(toastId.current);
      return;
    }
    let cancelled = false;
    queueMicrotask(() => {
      if (cancelled || toastId.current !== undefined) return;
      const id = toast({
        title: `有 ${count} 条未完成的草稿`,
        action: { label: "查看草稿", onAction: onOpen },
        onDismiss: () => { toastId.current = null; onDismiss(); },
      });
      toastId.current = id;
    });
    return () => { cancelled = true; };
  }, [active, count, toast, onOpen, onDismiss]);
  return null;
}

export default function DraftReminderToast(props: DraftReminderProps) {
  return <Toaster duration={9000}><DraftReminderNotice {...props} /></Toaster>;
}

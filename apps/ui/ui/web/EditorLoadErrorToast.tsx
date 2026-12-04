import { useEffect, useState } from "react";
import { Button } from "../components/button";
import { Toaster, useToastManager } from "../components/toast";

function EditorLoadErrorNotice({ retry }: { retry: () => void }) {
  const toast = useToastManager();
  const [dismissed, setDismissed] = useState(false);
  useEffect(() => {
    toast({
      id: "editor-load-error",
      title: "笔记编辑器加载失败",
      description: "如果重试后仍无法打开，请刷新当前页面。",
      duration: Infinity,
      action: { label: "重试加载", onAction: retry },
      cancel: { label: "刷新页面", onCancel: () => window.location.reload() },
      onDismiss: () => setDismissed(true),
    });
  }, [toast, retry]);
  return dismissed ? <Button variant="outline" size="sm" onClick={retry}>重试加载编辑器</Button> : null;
}

export default function EditorLoadErrorToast({ retry }: { retry: () => void }) {
  return <Toaster><EditorLoadErrorNotice retry={retry} /></Toaster>;
}

import { useRef, useState } from "react";
import { request, type RegisteredVault } from "../../src/bridge";
import { errorMessage } from "../../src/error-messages";
import { Button } from "../components/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "../components/dialog";

export default function VaultRemovalDialog({ vault, onClose, onRemoved }: {
  vault: RegisteredVault; onClose: () => void; onRemoved: (vaults: RegisteredVault[]) => void;
}) {
  const pending = useRef(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function confirm() {
    if (pending.current) return;
    pending.current = true;
    setBusy(true);
    setError("");
    try {
      const result = await request<{ vaults: RegisteredVault[] }>("removeVaultRecord", { vaultId: vault.vaultId });
      onRemoved(result.vaults);
      onClose();
    } catch (cause) {
      setError(errorMessage(cause));
      pending.current = false;
      setBusy(false);
    }
  }

  return <Dialog open onOpenChange={open => { if (!open && !pending.current) onClose(); }}>
    <DialogContent data-vault-removal="" showCloseButton={false}>
      <DialogHeader>
        <DialogTitle className="wrap-anywhere">从列表移除「{vault.name}」？</DialogTitle>
        <DialogDescription>只移除此 Mac 上的记录。笔记库文件和草稿都会保留，MCP 权限不变。以后可以重新打开该文件夹。</DialogDescription>
      </DialogHeader>
      {error && <p role="alert" className="text-sm text-error">{error}</p>}
      <DialogFooter>
        <Button variant="outline" autoFocus disabled={busy} onClick={onClose}>取消</Button>
        <Button disabled={busy} onClick={() => void confirm()}>{busy ? "正在移除…" : "移除"}</Button>
      </DialogFooter>
    </DialogContent>
  </Dialog>;
}

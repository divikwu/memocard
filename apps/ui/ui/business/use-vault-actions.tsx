import { Suspense, useState } from "react";
import type { RegisteredVault } from "../../src/bridge";
import { recoverableLazy } from "../components/recoverable-lazy";
import type { WorkspaceNavigationProps } from "./navigation-model";

const VaultRemovalDialog = recoverableLazy(() => import("./VaultRemovalDialog"), "移除笔记库记录");

export function useVaultActions(p: WorkspaceNavigationProps, vaults = p.registeredVaults ?? []) {
  const [target, setTarget] = useState<RegisteredVault | null>(null);
  const items = vaults.map(vault => {
    const duplicate = vaults.some(other => other.name === vault.name && other.vaultId !== vault.vaultId);
    const name = duplicate ? `${vault.name} (${vault.vaultId.slice(0, 8)})` : vault.name;
    return {
      ...vault, name, disabled: p.working,
      remove: !vault.active && vault.vaultId !== p.vaultId && p.onVaultListChange
        ? () => setTarget({ ...vault, name }) : undefined,
      run: () => {
        if (p.working) return;
        if (vault.active) p.onNavigate("notes", undefined, undefined); else p.onActivateVault(vault.vaultId);
      },
    };
  });
  const removalDialog = target && p.onVaultListChange && <Suspense fallback={null}>
    <VaultRemovalDialog vault={target} onClose={() => setTarget(null)} onRemoved={p.onVaultListChange} />
  </Suspense>;
  return { items, removalDialog };
}

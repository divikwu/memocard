import { Suspense, type ComponentProps } from "react";
import { recoverableLazy } from "../components/recoverable-lazy";

// Populated lists and editors do not need the mobile illustrations or their styles.
const Card = recoverableLazy(() => import("./MobileEmptyCard"), "空状态提示");

export function MobileEmptyState(props: ComponentProps<typeof Card>) {
  return <Suspense fallback={null}><Card {...props} /></Suspense>;
}

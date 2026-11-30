import { HugeiconsIcon } from "@hugeicons/react";
import { propertyIconGroups } from "./property-icon-groups";

const icons = new Map(Object.values(propertyIconGroups).flat().map(([name, , icon]) => [`icon:${name}`, icon]));

export function CatalogIcon({ value, fallback, className }: { value: string; fallback: React.ReactNode; className?: string }) {
  const icon = icons.get(value);
  return icon ? <HugeiconsIcon icon={icon} className={className} strokeWidth={2} aria-hidden="true" /> : fallback;
}

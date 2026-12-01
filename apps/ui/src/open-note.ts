import { parseId } from "./uuid";

export function subscribeToOpenNotes(target: EventTarget, onOpen: (id: string) => void): () => void {
  const handle = (event: Event) => {
    const detail: unknown = (event as CustomEvent).detail;
    if (!detail || typeof detail !== "object" || !("id" in detail) || typeof detail.id !== "string") return;
    const id = parseId(detail.id);
    if (id) onOpen(id);
  };
  target.addEventListener("memocard:open-note", handle);
  return () => target.removeEventListener("memocard:open-note", handle);
}

import { renderMermaidSVG } from "beautiful-mermaid";
import { mermaidSVG } from "./mermaid-svg";

export function renderNoteDiagram(source: string) {
  return mermaidSVG(renderMermaidSVG(source, {
    bg: "var(--color-background-surface)", fg: "var(--color-text-primary)", line: "var(--color-text-secondary)",
    accent: "var(--color-accent)", muted: "var(--color-text-secondary)", surface: "var(--color-background-muted)", border: "var(--color-border)",
    font: "var(--font-family-body)", transparent: true, padding: 4,
  }));
}

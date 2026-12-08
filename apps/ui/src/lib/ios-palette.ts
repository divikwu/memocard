export const IOS_PALETTE_KEYS = [
  "background", "card", "grouped", "collection", "control", "action", "control-selected", "pressed", "foreground", "control-text", "icon-primary", "icon-secondary", "icon-disabled", "text-accent", "icon-accent", "error", "muted", "muted-foreground", "fill-subtle", "accent", "border", "border-subtle", "divider", "shadow",
  "primary", "primary-foreground", "sidebar", "sidebar-foreground", "sidebar-accent", "sidebar-border", "sidebar-active-dark", "sidebar-disabled", "sidebar-icon",
  ...["default", "brown", "orange", "yellow", "green", "blue", "purple", "pink", "red"].flatMap(color => [`tag-${color}-bg`, `tag-${color}-fg`]),
] as const;

const IOS_PALETTE_TOKENS: Record<string, string> = {
  background: "--color-background-body", foreground: "--color-text-primary",
  "control-text": "--color-text-control-secondary", "icon-primary": "--color-icon-primary",
  "icon-secondary": "--color-icon-secondary", "icon-disabled": "--color-icon-disabled",
  "text-accent": "--color-text-accent", "icon-accent": "--color-icon-accent", error: "--color-error",
  card: "--color-background-card", grouped: "--color-background-grouped", collection: "--color-background-collection",
  control: "--color-background-control", action: "--color-background-action",
  "control-selected": "--color-control-selected", pressed: "--color-overlay-pressed",
  muted: "--color-background-muted", "muted-foreground": "--color-text-secondary",
  "fill-subtle": "--color-fill-subtle",
  accent: "--color-overlay-hover", border: "--color-border", "border-subtle": "--color-border-subtle", divider: "--color-divider", shadow: "--color-shadow",
  primary: "--color-accent", "primary-foreground": "--color-on-accent",
  sidebar: "--color-background-surface", "sidebar-foreground": "--color-text-primary",
  "sidebar-active-dark": "--color-tab-active", "sidebar-disabled": "--color-text-disabled", "sidebar-icon": "--color-icon-secondary",
  "sidebar-accent": "--color-overlay-hover", "sidebar-border": "--color-border",
};

// Resolve the same semantic tokens used by the unified Web and native content.
export function readIOSPalette(extraColors: Record<string, string> = {}): Record<string, number[]> | undefined {
  if (typeof CanvasRenderingContext2D === "undefined") return;
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 1;
  const context = canvas.getContext("2d", { willReadFrequently: true });
  if (!context) return;
  const theme = document.querySelector(".web-app.ui-theme") ?? document.documentElement;
  const style = getComputedStyle(theme);
  const colors: Record<string, number[]> = {};
  const tokens = IOS_PALETTE_KEYS.map(key => [key, style.getPropertyValue(IOS_PALETTE_TOKENS[key] ?? `--${key}`).trim()]);
  for (const [key, value] of [...tokens, ...Object.entries(extraColors)]) {
    if (!value) continue;
    context.clearRect(0, 0, 1, 1);
    if (value.startsWith("contrast-color(")) {
      // Canvas may silently keep the previous fill when given a CSS contrast-color() expression.
      canvas.hidden = true;
      canvas.style.color = value;
      theme.append(canvas);
      context.fillStyle = getComputedStyle(canvas).color;
      canvas.remove();
    } else {
      context.fillStyle = value;
    }
    context.fillRect(0, 0, 1, 1);
    colors[key] = Array.from(context.getImageData(0, 0, 1, 1).data);
  }
  return colors;
}

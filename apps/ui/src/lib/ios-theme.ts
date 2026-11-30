// Native rowRadius uses logical points, matching the resolved CSS viewport length.
export function readIOSThemeRadius(role: "element" | "card" | "page" | "compact" | "inner" = "element"): number | undefined {
  const theme = document.querySelector(".web-app.ui-theme") ?? document.documentElement;
  const token = `--radius-${role}`;
  if (!getComputedStyle(theme).getPropertyValue(token).trim()) return;
  const sample = document.createElement("span");
  sample.style.cssText = `position:fixed;width:0;height:0;visibility:hidden;pointer-events:none;border-top-left-radius:var(${token})`;
  theme.append(sample);
  const value = getComputedStyle(sample).borderTopLeftRadius;
  sample.remove();
  if (!/^\d+(?:\.\d+)?px$/.test(value)) return;
  return Number.parseFloat(value);
}

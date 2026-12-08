export const interfaceThemeLabels = {
  classic: "轻简",
  minimal: "经典",
} as const;

export const DEFAULT_INTERFACE_THEME = "minimal" satisfies keyof typeof interfaceThemeLabels;

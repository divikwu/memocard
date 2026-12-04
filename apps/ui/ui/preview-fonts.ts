import { FONT_CHOICES, SYSTEM_FONT_FAMILY } from "../src/lib/font-options";

const sansFallback = '"Noto Sans SC Variable", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif';
const serifFallback = '"Noto Serif SC Variable", Georgia, serif';
const monoFallback = '"Noto Sans SC Variable", ui-monospace, "SF Mono", Monaco, Consolas, "Liberation Mono", "Courier New", monospace';

const fontDefinitions = [
  { id: "system", label: "系统默认", fontFamily: SYSTEM_FONT_FAMILY, group: "Sans" },
  { id: "geist", label: "Geist", fontFamily: `"Geist Variable", ${sansFallback}`, group: "Sans" },
  { id: "inter", label: "Inter", fontFamily: `"Inter Variable", ${sansFallback}`, group: "Sans" },
  { id: "noto-sans", label: "Noto Sans", fontFamily: `"Noto Sans Variable", ${sansFallback}`, group: "Sans" },
  { id: "nunito-sans", label: "Nunito Sans", fontFamily: `"Nunito Sans Variable", ${sansFallback}`, group: "Sans" },
  { id: "figtree", label: "Figtree", fontFamily: `"Figtree Variable", ${sansFallback}`, group: "Sans" },
  { id: "roboto", label: "Roboto", fontFamily: `"Roboto Variable", ${sansFallback}`, group: "Sans" },
  { id: "raleway", label: "Raleway", fontFamily: `"Raleway Variable", ${sansFallback}`, group: "Sans" },
  { id: "dm-sans", label: "DM Sans", fontFamily: `"DM Sans Variable", ${sansFallback}`, group: "Sans" },
  { id: "public-sans", label: "Public Sans", fontFamily: `"Public Sans Variable", ${sansFallback}`, group: "Sans" },
  { id: "outfit", label: "Outfit", fontFamily: `"Outfit Variable", ${sansFallback}`, group: "Sans" },
  { id: "oxanium", label: "Oxanium", fontFamily: `"Oxanium Variable", ${sansFallback}`, group: "Sans" },
  { id: "manrope", label: "Manrope", fontFamily: `"Manrope Variable", ${sansFallback}`, group: "Sans" },
  { id: "space-grotesk", label: "Space Grotesk", fontFamily: `"Space Grotesk Variable", ${sansFallback}`, group: "Sans" },
  { id: "montserrat", label: "Montserrat", fontFamily: `"Montserrat Variable", ${sansFallback}`, group: "Sans" },
  { id: "ibm-plex-sans", label: "IBM Plex Sans", fontFamily: `"IBM Plex Sans Variable", ${sansFallback}`, group: "Sans" },
  { id: "source-sans-3", label: "Source Sans 3", fontFamily: `"Source Sans 3 Variable", ${sansFallback}`, group: "Sans" },
  { id: "instrument-sans", label: "Instrument Sans", fontFamily: `"Instrument Sans Variable", ${sansFallback}`, group: "Sans" },
  { id: "geist-mono", label: "Geist Mono", fontFamily: `"Geist Mono Variable", ${monoFallback}`, group: "Mono" },
  { id: "jetbrains-mono", label: "JetBrains Mono", fontFamily: `"JetBrains Mono Variable", ${monoFallback}`, group: "Mono" },
  { id: "noto-serif", label: "Noto Serif", fontFamily: `"Noto Serif Variable", ${serifFallback}`, group: "Serif" },
  { id: "roboto-slab", label: "Roboto Slab", fontFamily: `"Roboto Slab Variable", ${serifFallback}`, group: "Serif" },
  { id: "merriweather", label: "Merriweather", fontFamily: `"Merriweather Variable", ${serifFallback}`, group: "Serif" },
  { id: "lora", label: "Lora", fontFamily: `"Lora Variable", ${serifFallback}`, group: "Serif" },
  { id: "playfair-display", label: "Playfair Display", fontFamily: `"Playfair Display Variable", ${serifFallback}`, group: "Serif" },
  { id: "eb-garamond", label: "EB Garamond", fontFamily: `"EB Garamond Variable", ${serifFallback}`, group: "Serif" },
  { id: "system-mono", label: "System Mono", fontFamily: 'ui-monospace, "SF Mono", Monaco, Consolas, "Liberation Mono", "Courier New", monospace', group: "Mono" },
] as const;

// Existing device preferences remain available without expanding the toolbar.
export const LEGACY_PREVIEW_FONTS = [
  { id: "noto-sans-sc", label: "Noto Sans SC", fontFamily: '"Noto Sans SC Variable", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif', group: "Sans" },
  { id: "pingfang", label: "PingFang", fontFamily: '"PingFang SC", "Noto Sans SC Variable", system-ui, sans-serif', group: "Sans" },
  { id: "songti", label: "Songti", fontFamily: '"Songti SC", "STSong", "Noto Serif SC Variable", serif', group: "Serif" },
] as const;
export const PREVIEW_FONTS = FONT_CHOICES.map(id => fontDefinitions.find(font => font.id === id)!);
export type PreviewFont = (typeof fontDefinitions)[number]["id"] | (typeof LEGACY_PREVIEW_FONTS)[number]["id"];
const allFonts = [...fontDefinitions, ...LEGACY_PREVIEW_FONTS];
export const getPreviewFont = (font: PreviewFont) => allFonts.find(option => option.id === font)!;
export const isPreviewFont = (font: unknown): font is PreviewFont => allFonts.some(option => option.id === font);

export function loadPreviewFonts(fonts: PreviewFont[], includeChineseCompanion = true): Promise<unknown[]> {
  const downloadable = fonts.filter(font => font !== "system" && font !== "system-mono" && (includeChineseCompanion || (font !== "pingfang" && font !== "songti")));
  if (!downloadable.length) return Promise.resolve([]);
  return import("./preview-font-faces").then(module => module.loadFontFaces(downloadable, includeChineseCompanion));
}

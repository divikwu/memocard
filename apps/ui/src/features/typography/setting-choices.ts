import { defaults, measurePresets, type Typography } from "./preferences";
import { noteLineHeights, noteParagraphGap, STANDARD_PARAGRAPH_GAP } from "./scale";

export const typographyLabels: Record<keyof Typography, string> = { measure: "行宽", size: "字号", leading: "行高", flow: "段落间距" };
const names: Record<string, string> = { "1.5": "标准", "1.6": "舒适", "1.75": "宽松", "1.9": "更宽松" };
const sizeNames: Record<string, string> = { "14": "小字号（14px）", "16": "标准（16px）" };
export const typographyChoiceLabel = (key: keyof Typography, value: string, size: string) => key === "measure" ? measurePresets[value].label : key === "size" ? sizeNames[value] : key === "leading" ? `${names[value]}（${noteLineHeights[size][value]}px）` : value === defaults.flow ? `标准（${STANDARD_PARAGRAPH_GAP}px）` : `随字号（${noteParagraphGap(size, value)}px）`;

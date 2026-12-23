// Export Hugeicons vector templates used by native iOS controls.
import { propertyIconGroups } from "../apps/ui/ui/business/property-icon-groups.ts";
import { mobileSidebarIcons } from "../apps/ui/ui/business/mobile-sidebar-icons.ts";
import { Tag01Icon } from "./hugeicons-tag-01.mjs";
import { createRequire } from "node:module";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const require = createRequire(new URL("../apps/ui/package.json", import.meta.url));
const { createElement } = require("react");
const { renderToStaticMarkup } = require("react-dom/server");
const { HugeiconsIcon } = require("@hugeicons/react");
const license = await readFile(join(dirname(require.resolve("@hugeicons/core-free-icons/package.json")), "LICENSE.md"), "utf8");
function renderGlyph(icon, size = 24, strokeWidth = 2) {
  return renderToStaticMarkup(createElement(HugeiconsIcon, { icon, size, color: "#000000", strokeWidth, absoluteStrokeWidth: true })).replaceAll("currentColor", "#000000");
}

export const sidebarSvgs = Object.fromEntries(Object.entries(mobileSidebarIcons).map(([name, icon]) => [name, renderGlyph(icon)]));
const tagSvgs = Object.fromEntries(Object.values(propertyIconGroups).flat().map(([name, , icon]) => [`tag-${name}`, renderGlyph(icon)]));

const settingsIcons = [
  "AlertCircle", "Colors", "DarkMode", "Heading", "HorizontalResize", "Layout01", "PaintBoard",
  "ParagraphSpacing", "Refresh01", "TextFont", "TextSmallcaps", "VerticalResize",
];
export const settingsSvgs = Object.fromEntries(settingsIcons.map(name =>
  [`Settings-${name}`, renderGlyph(require(`@hugeicons/core-free-icons/${name}Icon`))]));

const editorIcons = [
  "ArrowLeft01", "AtSign", "CodeXml", "Copy01", "Delete02", "Folder01", "Highlighter",
  "LeftToRightListNumber", "LeftToRightListStar", "MinusSign", "MoreHorizontal", "Pin", "PinOff",
  "Profile", "Quote", "SlidersHorizontal", "TextBold", "TextItalic", "Tick02",
];
export const editorSvgs = Object.fromEntries(editorIcons.map(name =>
  [`Editor-${name}`, renderGlyph(require(`@hugeicons/core-free-icons/${name}Icon`))]));

const layoutSvgs = {
  // Double the canvas and stroke together for the system share sheet.
  "PhotoShare-Delete02": renderGlyph(require("@hugeicons/core-free-icons/Delete02Icon"), 48, 4),
  "PhotoShare-Download01": renderGlyph(require("@hugeicons/core-free-icons/Download01Icon"), 48, 4),
  "PhotoShare-Copy01": renderGlyph(require("@hugeicons/core-free-icons/Copy01Icon"), 48, 4),
  "Sidebar-image-recovery": renderGlyph(require("@hugeicons/core-free-icons/ImageCounterClockwiseIcon")),
  "Sidebar-emoji-smile": renderGlyph(require("@hugeicons/core-free-icons/SmileIcon")),
  "Sidebar-emoji-spoon-and-fork": renderGlyph(require("@hugeicons/core-free-icons/SpoonAndForkIcon")),
  "Sidebar-emoji-shapes": renderGlyph(require("@hugeicons/core-free-icons/ShapesIcon")),
  "Sidebar-tag-01": renderGlyph(Tag01Icon),
  "Capture-tag": renderGlyph(Tag01Icon, 20),
  "Tags-add": renderGlyph(require("@hugeicons/core-free-icons/TagsIcon"), 20),
  "Vault-add": renderGlyph(require("@hugeicons/core-free-icons/Add01Icon")),
  "Vault-menu": renderGlyph(require("@hugeicons/core-free-icons/Menu09Icon")),
  "Property-sort": renderGlyph(require("@hugeicons/core-free-icons/Sorting05Icon")),
  "Collection-filter": renderGlyph(require("@hugeicons/core-free-icons/FilterHorizontalIcon")),
  "Layout-cards": renderGlyph(require("@hugeicons/core-free-icons/GridViewIcon")),
  "Layout-list": renderGlyph(require("@hugeicons/core-free-icons/LeftToRightListBulletIcon")),
};

export async function buildSidebarIcons({ check = false, outputRoot = root } = {}) {
  const stale = [];
  const groups = Object.entries(propertyIconGroups).map(([title, entries]) => {
    const choices = entries.map(([key, label]) => `            (${JSON.stringify(key)}, ${JSON.stringify(label)}),`);
    return [`        (${JSON.stringify(title)}, "tag-${entries[0][0]}", [`, ...choices, "        ]),"].join("\n");
  });
  const files = [["apps/apple/Sources/IOSPropertyIconCatalog.generated.swift", [
    "// Generated from property-icon-groups.ts by pnpm icons:build.",
    "enum IOSPropertyIconCatalog {",
    "    static let groups: [(title: String, symbol: String, choices: [(String, String)])] = [",
    ...groups, "    ]", "}", "",
  ].join("\n")]];
  const sidebarAssets = Object.entries({ ...sidebarSvgs, ...tagSvgs }).map(([name, svg]) => [`Sidebar-${name}`, svg]);
  for (const [symbol, svg] of [...sidebarAssets, ...Object.entries({ ...settingsSvgs, ...layoutSvgs, ...editorSvgs })]) {
    const directory = `apps/apple/Resources/Assets.xcassets/${symbol}.imageset`;
    const outputs = {
      "icon.svg": `<!-- ${license.replace(/^---$/gm, "")} -->\n${svg}\n`,
      "Contents.json": JSON.stringify({
        images: [{ filename: "icon.svg", idiom: "universal" }],
        info: { author: "xcode", version: 1 },
        properties: { "preserves-vector-representation": true, "template-rendering-intent": "template" },
      }, null, 2) + "\n",
    };
    for (const [filename, content] of Object.entries(outputs)) {
      files.push([join(directory, filename), content]);
    }
  }
  for (const [destination, content] of files) {
    const path = join(outputRoot, destination);
    let existing;
    try { existing = await readFile(path, "utf8"); } catch (error) {
      if (error.code !== "ENOENT") throw error;
    }
    if (existing === content) continue;
    if (check) stale.push(destination);
    else {
      await mkdir(dirname(path), { recursive: true });
      await writeFile(path, content);
    }
  }
  if (stale.length) throw new Error(`Native icon outputs are missing or stale:\n${stale.join("\n")}\nRun pnpm icons:build.`);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  if (args.length > 1 || args.some(arg => arg !== "--check")) throw new Error("Usage: node scripts/generate-sidebar-icons.mjs [--check]");
  await buildSidebarIcons({ check: args.includes("--check") });
  console.log(args.includes("--check") ? "Native icon outputs are current." : "Generated native icon assets.");
}

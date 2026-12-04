import { readFile, readdir } from "node:fs/promises";
import { resolve } from "node:path";

async function filesAt(directory) {
  const entries = await readdir(directory, { withFileTypes: true });
  return (await Promise.all(entries.map(entry => {
    const path = resolve(directory, entry.name);
    return entry.isDirectory() ? filesAt(path) : [path];
  }))).flat();
}

const files = ["apps/ui/package.json", "pnpm-lock.yaml", ...(await filesAt("apps/ui/src")), ...(await filesAt("apps/ui/ui"))];
for (const file of files.filter(file => /\.(?:json|yaml|tsx?|css)$/.test(file))) {
  if (/(?:@base-ui\/|radix)/i.test(await readFile(file, "utf8"))) throw new Error(`Retired primitive reference in active UI: ${file}`);
}
const config = JSON.parse(await readFile("apps/ui/components.json", "utf8"));
if (config.style !== "ui-sdk-luma" || config.tailwind.css !== "ui/styles.css" || config.aliases.ui !== "@ui/components" || config.aliases.utils !== "@ui/lib/utils") throw new Error("shadcn must generate the current Luma components and theme.");
console.log("UI primitives passed: UI SDK; no Base UI or Radix in source, dependencies or lockfile.");

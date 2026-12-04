import type { Plugin } from "vite";

export const retryModuleSources = {
  "note-appearance": "ui/web/NoteAppearanceMenu.tsx",
  "tag-options": "src/VirtualTagOptions.tsx",
} as const;

export function retryModuleEntries(): Plugin {
  return {
    name: "retry-module-entries",
    apply: "build",
    transformIndexHtml: {
      order: "post",
      handler(_html, { bundle }) {
        const chunks = Object.values(bundle ?? {});
        return Object.entries(retryModuleSources).flatMap(([name, source]) => {
          const entry = chunks.find(chunk => chunk.type === "chunk" && chunk.facadeModuleId?.endsWith("/" + source));
          return entry ? [{ tag: "meta", attrs: { name: `memocard-module-${name}`, content: `./${entry.fileName}` } }] : [];
        });
      },
    },
  };
}

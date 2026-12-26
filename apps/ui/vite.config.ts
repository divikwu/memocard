import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath, URL } from "node:url";
import { retryModuleEntries } from "./retry-module-entries";

export default defineConfig({
  test: { setupFiles: [fileURLToPath(new URL("./test-support/dom-platform.ts", import.meta.url))] },
  publicDir: fileURLToPath(new URL("./public", import.meta.url)),
  base: "./",
  resolve: { alias: {
    "@": fileURLToPath(new URL("./src", import.meta.url)),
    "@ui": fileURLToPath(new URL("./ui", import.meta.url)),
  } },
  worker: { format: "es" },
  server: { host: "127.0.0.1", port: 5180, strictPort: true },
  plugins: [react(), tailwindcss(), retryModuleEntries(), {
    name: "app-content-policy",
    apply: "build",
    generateBundle() {
      this.emitFile({ type: "asset", fileName: "licenses/exifr.txt",
        source: readFileSync(new URL("../LICENSE", import.meta.resolve("exifr")), "utf8") });
      const vectorTile = import.meta.resolve("@mapbox/vector-tile");
      const geometry = createRequire(vectorTile).resolve("@mapbox/point-geometry");
      this.emitFile({ type: "asset", fileName: "licenses/photo-map.txt", source: [
        readFileSync(new URL("./LICENSE.txt", vectorTile), "utf8"),
        readFileSync(new URL("./LICENSE", import.meta.resolve("pbf")), "utf8"),
        readFileSync(join(dirname(geometry), "LICENSE"), "utf8"),
      ].join("\n\n") });
      const notices = new URL("./licenses/", import.meta.resolve("@wasmedia/wlibraw"));
      const files = ["../../LICENSE", "../../LICENSE-libraw", ...readdirSync(notices).sort()];
      const source = files.map(name => name.split("/").at(-1) + "\n" +
        readFileSync(new URL(name, notices), "utf8")).join("\n\n");
      this.emitFile({ type: "asset", fileName: "licenses/wlibraw.txt", source });
    },
    transformIndexHtml: () => [{
      tag: "meta",
      attrs: {
        "http-equiv": "Content-Security-Policy",
        content: "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; font-src 'self'; img-src 'self' blob:; connect-src 'self' https://vector.openstreetmap.org; media-src blob:; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'",
      },
      injectTo: "head-prepend",
    }],
  }],
  build: {
    outDir: fileURLToPath(new URL("./dist", import.meta.url)),
    emptyOutDir: true,
    manifest: true,
    target: "safari16.4",
    assetsInlineLimit: 0,
    rolldownOptions: { output: { codeSplitting: { groups: [
      // Keep local bootstrap modules separate from the eager UI groups:
      // browser-runtime awaits a dynamic storage graph that imports shared local helpers.
      { name: "initial-vendor", test: /node_modules/, tags: ["$initial"] },
      // Share the bridge's synchronous helpers across the shell and lazy vault menus.
      // Do not group browser-runtime here: it awaits the browser storage graph.
      { name: "bridge-helpers", test: /\/apps\/ui\/src\/(client-mode|web-connection|uuid|error-messages)\.ts$/, tags: ["$initial"], includeDependenciesRecursively: false },
      // Coalesce only eager UI modules. Pulling their shared storage dependencies
      // into this chunk would create an async bootstrap cycle with browser-runtime.
      { name: "initial-ui", test: /\/apps\/ui\/ui\//, tags: ["$initial"], includeDependenciesRecursively: false },
    ] } } },
  },
});

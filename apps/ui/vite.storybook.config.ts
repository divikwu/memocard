import { fileURLToPath } from "node:url";
import path from "node:path";
import { defineConfig } from "vitest/config";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";

const uiRoot = fileURLToPath(new URL(".", import.meta.url));

export default defineConfig({
  test: { setupFiles: [fileURLToPath(new URL("./test-support/dom-platform.ts", import.meta.url))] },
  root: fileURLToPath(new URL("./ui", import.meta.url)),
  cacheDir: fileURLToPath(new URL("./node_modules/.vite-ui", import.meta.url)),
  resolve: { alias: { "@ui": path.join(uiRoot, "ui"), "@": path.join(uiRoot, "src") } },
  optimizeDeps: { include: [
    "@tiptap/pm/gapcursor",
    "@tanstack/react-virtual", "react-markdown", "rehype-katex", "rehype-raw", "rehype-sanitize", "remark-gfm", "remark-math",
    ...[
      "Agreement01", "AlarmClock", "Album01", "Apple01", "Archive02", "ArrowDown02", "ArrowUp02",
      "ArtificialIntelligence01", "Attachment01", "Backpack01", "Basketball01", "BatteryFull", "BedSingle01",
      "Bicycle01", "Boat", "BookOpen01", "Bookmark01", "Briefcase01", "Building03", "Bus01", "Cake", "Calculator01",
      "CheckmarkCircle02", "Clapperboard", "CloudServer", "Code", "Comment01", "Compass01", "ContactBook", "Cpu",
      "Database01", "Diploma", "Dumbbell01", "Files01", "FilmRoll01", "Fire", "Fish", "Flower", "GameController01",
      "Gift", "GraduationCap", "Grid2x2", "HardDrive", "Headphones", "HeartAdd", "Home01", "Hotel01", "Hourglass",
      "Inbox", "Invoice01", "Keyboard", "LaptopMinimal", "Leaf01", "Library", "ListChecks", "Location01", "Mail01",
      "Maps", "Medicine01", "MeetingRoom", "Megaphone01", "Mic01", "Moon02", "Mountain", "Mouse01", "MusicNote01",
      "Note", "NotebookTabs", "PaintBrush01", "PenTool01", "Podcast", "Presentation01", "Printer", "Radio01", "Rain",
      "Rainbow", "Restaurant01", "Rocket01", "RunningShoes", "Settings01", "ShoppingBag01", "SmartPhone01",
      "Snowflake", "Star", "StickyNote01", "Subtitle", "Sun01", "Sunrise", "Target01", "Task01", "Tea", "Telephone",
      "TextBold", "TextItalic", "ThoughtBubble", "Ticket01", "Train01", "Tree01", "Umbrella", "Usb", "UserGroup",
      "Video01", "Wallet01", "Waves", "Wifi01", "Wind", "Wrench01",
    ].map(icon => `@hugeicons/core-free-icons/${icon}Icon`),
  ] },
  plugins: [{
    name: "isolated-ui-data",
    enforce: "pre",
    resolveId(source, importer) {
      if (!importer) return;
      const resolved = source.startsWith("@/") ? path.join(uiRoot, "src", source.slice(2))
        : source.startsWith(".") ? path.resolve(path.dirname(importer.split("?")[0]), source) : "";
      if (["bridge", "browser-runtime", "client-mode"].some(name => resolved.replace(/\.[tj]sx?$/, "") === path.join(uiRoot, "src", name))) return path.join(uiRoot, "test-support/bridge.ts");
    },
    configureServer(server) {
      server.middlewares.use((req, res, next) => {
        if (req.url?.startsWith("/api/")) {
          res.statusCode = 403;
          res.end("MemoCard UI Storybook uses fixtures; real data APIs are unavailable.");
          return;
        }
        next();
      });
    },
  }, react(), tailwindcss()],
});

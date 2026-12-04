import { getPreviewFont, type PreviewFont } from "./preview-fonts";

const loaders = {
  geist: () => Promise.all([import("@fontsource-variable/geist/wght.css"), import("@fontsource-variable/geist/wght-italic.css")]),
  inter: () => Promise.all([import("@fontsource-variable/inter/wght.css"), import("@fontsource-variable/inter/wght-italic.css")]),
  "noto-sans": () => Promise.all([import("@fontsource-variable/noto-sans/wght.css"), import("@fontsource-variable/noto-sans/wght-italic.css")]),
  "nunito-sans": () => Promise.all([import("@fontsource-variable/nunito-sans/wght.css"), import("@fontsource-variable/nunito-sans/wght-italic.css")]),
  figtree: () => Promise.all([import("@fontsource-variable/figtree/wght.css"), import("@fontsource-variable/figtree/wght-italic.css")]),
  roboto: () => Promise.all([import("@fontsource-variable/roboto/wght.css"), import("@fontsource-variable/roboto/wght-italic.css")]),
  raleway: () => Promise.all([import("@fontsource-variable/raleway/wght.css"), import("@fontsource-variable/raleway/wght-italic.css")]),
  "dm-sans": () => Promise.all([import("@fontsource-variable/dm-sans/wght.css"), import("@fontsource-variable/dm-sans/wght-italic.css")]),
  "public-sans": () => Promise.all([import("@fontsource-variable/public-sans/wght.css"), import("@fontsource-variable/public-sans/wght-italic.css")]),
  outfit: () => import("@fontsource-variable/outfit/wght.css"),
  oxanium: () => import("@fontsource-variable/oxanium/wght.css"),
  manrope: () => import("@fontsource-variable/manrope/wght.css"),
  "space-grotesk": () => import("@fontsource-variable/space-grotesk/wght.css"),
  montserrat: () => Promise.all([import("@fontsource-variable/montserrat/wght.css"), import("@fontsource-variable/montserrat/wght-italic.css")]),
  "ibm-plex-sans": () => Promise.all([import("@fontsource-variable/ibm-plex-sans/wght.css"), import("@fontsource-variable/ibm-plex-sans/wght-italic.css")]),
  "source-sans-3": () => Promise.all([import("@fontsource-variable/source-sans-3/wght.css"), import("@fontsource-variable/source-sans-3/wght-italic.css")]),
  "instrument-sans": () => Promise.all([import("@fontsource-variable/instrument-sans/wght.css"), import("@fontsource-variable/instrument-sans/wght-italic.css")]),
  "geist-mono": () => Promise.all([import("@fontsource-variable/geist-mono/wght.css"), import("@fontsource-variable/geist-mono/wght-italic.css")]),
  "jetbrains-mono": () => Promise.all([import("@fontsource-variable/jetbrains-mono/wght.css"), import("@fontsource-variable/jetbrains-mono/wght-italic.css")]),
  "noto-serif": () => Promise.all([import("@fontsource-variable/noto-serif/wght.css"), import("@fontsource-variable/noto-serif/wght-italic.css")]),
  "roboto-slab": () => import("@fontsource-variable/roboto-slab/wght.css"),
  merriweather: () => Promise.all([import("@fontsource-variable/merriweather/wght.css"), import("@fontsource-variable/merriweather/wght-italic.css")]),
  lora: () => Promise.all([import("@fontsource-variable/lora/wght.css"), import("@fontsource-variable/lora/wght-italic.css")]),
  "playfair-display": () => Promise.all([import("@fontsource-variable/playfair-display/wght.css"), import("@fontsource-variable/playfair-display/wght-italic.css")]),
  "eb-garamond": () => Promise.all([import("@fontsource-variable/eb-garamond/wght.css"), import("@fontsource-variable/eb-garamond/wght-italic.css")]),
  "noto-sans-sc": () => import("@fontsource-variable/noto-sans-sc/wght.css"),
} satisfies Record<Exclude<PreviewFont, "system" | "system-mono" | "pingfang" | "songti">, () => Promise<unknown>>;

const pending = new Map<string, Promise<unknown>>();
let retryAttempt = 0;

function retryFailedFontFaces(families: string[]) {
  const failed = [...document.fonts].filter(face => face.status === "error" && families.includes(face.family.replace(/["']/g, "")));
  if (!failed.length) return;
  const attempt = String(++retryAttempt);
  for (const sheet of document.styleSheets) {
    let rules: CSSRuleList;
    try { rules = sheet.cssRules; } catch { continue; }
    for (let index = 0; index < rules.length; index++) {
      const rule = rules[index];
      if (rule.type !== CSSRule.FONT_FACE_RULE) continue;
      const { style } = rule as CSSFontFaceRule;
      if (!failed.some(face => face.family.replace(/["']/g, "") === style.getPropertyValue("font-family").replace(/["']/g, "")
        && face.style === (style.getPropertyValue("font-style") || "normal")
        && face.weight === (style.getPropertyValue("font-weight") || "normal")
        && face.unicodeRange.replace(/\s/g, "").toLowerCase() === (style.getPropertyValue("unicode-range") || "U+0-10FFFF").replace(/\s/g, "").toLowerCase())) continue;
      const source = style.getPropertyValue("src").replace(/url\((["']?)(.*?)\1\)/g, (_match, _quote, source: string) => {
        const url = new URL(source, sheet.href || document.baseURI);
        url.searchParams.set("font-retry", attempt);
        return `url("${url.href}")`;
      });
      // Firefox cannot mutate font descriptors; replace the failed face's rule.
      const descriptors = Array.from(style, name => `${name}: ${name === "src" ? source : style.getPropertyValue(name)};`).join(" ");
      sheet.insertRule(`@font-face { ${descriptors} }`, index);
      sheet.deleteRule(index + 1);
    }
  }
}

export function loadFontFaces(fonts: PreviewFont[], includeChineseCompanion = true): Promise<unknown[]> {
  return Promise.all([...new Set(fonts)].map(font => {
    if (font === "system" || font === "system-mono") return Promise.resolve();
    const key = `${font}:${includeChineseCompanion}`;
    let request = pending.get(key);
    if (!request) {
      const option = getPreviewFont(font);
      const stack = option.fontFamily.split(",").map(family => family.trim().replace(/["']/g, ""));
      const companions = includeChineseCompanion ? stack.filter(family => family.endsWith(" SC Variable")) : [];
      const families = [...new Set([...(font === "songti" || font === "pingfang" ? [] : [stack[0]]), ...companions])];
      request = Promise.all([
        font === "songti" || font === "pingfang" ? Promise.resolve() : loaders[font](),
        ...(companions.includes("Noto Sans SC Variable") ? [import("@fontsource-variable/noto-sans-sc/wght.css")] : []),
        ...(companions.includes("Noto Serif SC Variable") ? [import("@fontsource-variable/noto-serif-sc/wght.css")] : []),
      ]).then(async () => {
        retryFailedFontFaces(families);
        const faces = await Promise.all(families.map(async family => {
          // Common punctuation overlaps many CJK subsets; use Han characters only.
          const loaded = await document.fonts.load(`400 16px "${family}"`, family.endsWith(" SC Variable") ? "中文" : "Aa");
          if (!loaded.length) throw new Error(`Unable to load ${option.label}.`);
          return loaded;
        }));
        await document.fonts.ready;
        if ([...document.fonts].some(face => face.status === "error" && families.includes(face.family.replace(/["']/g, "")))) throw new Error(`Unable to load ${option.label}.`);
        return faces[0];
      }).catch(error => {
        pending.delete(key);
        throw error;
      });
      pending.set(key, request);
    }
    return request;
  }));
}

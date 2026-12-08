// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeAll, beforeEach, expect, it, vi } from "vitest";
const bridge = vi.hoisted(() => { window.__memocardNativeChrome = true; return { request: vi.fn() }; });
vi.mock("../../src/bridge", () => ({
  request: bridge.request, reconnectVault: vi.fn(), isBrowserVault: false, isLocalWeb: false, isConnectedClient: true,
  errorMessage: (cause: unknown) => cause instanceof Error ? cause.message : "操作未完成",
}));
import { App } from "../../src/App";
import type { NativeSurface } from "../../src/ios-native";
import { createWorkspaceFixture } from "../web/workspace-fixture";
import { TypographyProvider } from "../../src/features/typography/TypographyProvider";
import { WebAppearanceProvider } from "../web/WebAppearance";
import { preloadWebEditor } from "../web/WebAppView";

type Published = NativeSurface & { id: string; instance: string; remove?: boolean };
const surface = (id: string): Published | undefined => bridge.request.mock.calls.filter(([operation, params]) => operation === "updateNativeSurface" && params.id === id && !params.remove).at(-1)?.[1];
function send(id: string, action: string, value?: string) {
  const instance = surface(id)?.instance;
  expect(instance).toBeTypeOf("string");
  act(() => window.dispatchEvent(new CustomEvent("memocard:native-action", { detail: { surface: id, instance, action, value } })));
}
beforeAll(async () => { await Promise.all([preloadWebEditor(), import("../business/QuickCapture"), import("../business/NoteSearchDialog"), import("./IOSAppChrome")]); }, 30_000);
let systemDark = false;
const appearanceListeners = new Set<() => void>();
beforeEach(() => {
  systemDark = false; appearanceListeners.clear();
  localStorage.clear(); bridge.request.mockReset(); history.replaceState(null, "", "#/notes");
  document.elementFromPoint = () => null;
  Range.prototype.getClientRects = () => [] as unknown as DOMRectList;
  Range.prototype.getBoundingClientRect = () => new DOMRect();
  Object.defineProperty(document, "fonts", { configurable: true, value: Object.assign(new EventTarget(), { load: vi.fn(async () => [{}]), [Symbol.iterator]: function* () {} }) });
  vi.stubGlobal("innerWidth", 390);
  vi.stubGlobal("matchMedia", vi.fn((query: string) => ({ get matches() { return query.includes("max-width") || systemDark; }, media: query, addEventListener: (_name: string, callback: () => void) => { if (query.includes("prefers-color-scheme")) appearanceListeners.add(callback); }, removeEventListener: (_name: string, callback: () => void) => { appearanceListeners.delete(callback); } })));
  vi.stubGlobal("ResizeObserver", class { observe() {} unobserve() {} disconnect() {} });
  vi.stubGlobal("scrollBy", vi.fn());
});
afterEach(async () => { cleanup(); await act(async () => {}); vi.restoreAllMocks(); vi.unstubAllGlobals(); });

async function mount() {
  const fixture = await createWorkspaceFixture();
  bridge.request.mockImplementation(async (operation: string, params: Record<string, unknown> = {}) => {
    if (operation === "updateNativeSurface") return {};
    const result = await fixture.request(operation, params);
    return operation === "getEnvironment" ? { ...(result as object), platform: "ios", storage: "native" } : result;
  });
  await act(async () => { render(<TypographyProvider><WebAppearanceProvider><App /></WebAppearanceProvider></TypographyProvider>); });
  await screen.findByRole("button", { name: "打开 今天的手冲记录" });
  await waitFor(() => expect(surface("chrome")?.bottom?.map(action => action.id)).toEqual(["search", "capture"]));
  return fixture;
}

it("binds native page segments to the home collection and tag directory", async () => {
  await mount();
  const selected = () => surface("page-segments")?.sections?.[0].actions?.find(item => item.selected)?.id;
  send("chrome", "home");
  await waitFor(() => expect(selected()).toBe("recent"));
  send("page-segments", "pinned");
  await waitFor(() => expect(selected()).toBe("pinned"));
  send("chrome", "tags");
  await waitFor(() => expect(selected()).toBe("all"));
  send("page-segments", "groups");
  await screen.findByText("还没有标签群组");
  expect(selected()).toBe("groups");
  send("page-segments", "all");
  await waitFor(() => expect(screen.queryByText("还没有标签群组")).toBeNull());
  expect(selected()).toBe("all");
});

it("mounts the native chrome from the default App and routes native navigation, search and back actions", async () => {
  localStorage.setItem("memocard-web-appearance-v1", JSON.stringify({ interfaceTheme: "minimal" }));
  await mount();
  expect(screen.queryByRole("navigation", { name: "桌面导航" })).toBeNull();
  expect(document.querySelector(".web-app[data-native-chrome=true]")).not.toBeNull();
  expect(document.querySelector(".web-app-header")).toBeNull();
  expect(screen.queryByRole("button", { name: "搜索全部笔记" })).toBeNull();
  send("chrome", "navigation"); send("navigation", "tags");
  fireEvent.click(await screen.findByRole("button", { name: "查看标签 设计 的笔记" }));
  await screen.findByRole("button", { name: "打开 让设计语言走进真实页面" });
  await waitFor(() => expect(surface("chrome")?.title).toBe("# 设计"));
  expect(surface("navigation")?.presented).toBe(false);
  send("chrome", "search");
  await waitFor(() => expect(surface("search")?.presented).toBe(true));
  send("search", "query", "咖啡");
  await waitFor(() => expect(surface("search")?.sections?.some(section => section.actions?.some(action => action.title === "今天的手冲记录"))).toBe(true));
  const note = surface("search")!.sections!.flatMap(section => section.actions ?? []).find(action => action.title === "今天的手冲记录")!;
  send("search", note.id);
  await screen.findByRole("textbox", { name: "笔记内容" });
  expect(surface("chrome")?.leading?.id).toBe("back");
  expect(screen.queryByRole("dialog", { name: "搜索笔记" })).toBeNull();
  send("chrome", "back");
  await waitFor(() => expect(surface("search")?.presented).toBe(true));
  expect(surface("search")?.sections?.[0].fields?.[0].value).toBe("咖啡");
});

it("keeps the native capture mounted and saves text into the controller's refreshed list", async () => {
  const fixture = await mount();
  send("chrome", "capture");
  await waitFor(() => expect(surface("capture")?.presented).toBe(true));
  expect(screen.queryByRole("dialog", { name: "快速记录" })).toBeNull();
  send("capture", "text", "原生统一界面快速记录"); send("capture", "record");
  await waitFor(() => expect(fixture.snapshot().notes.some(note => note.body === "原生统一界面快速记录")).toBe(true));
  await waitFor(() => expect(surface("capture")?.presented).toBe(false));
  const saved = fixture.snapshot().notes.find(note => note.body === "原生统一界面快速记录")!;
  await waitFor(() => expect(document.querySelector(`[data-note-id="${saved.id}"]`)).not.toBeNull());
});

it("routes a native search retry through the shared search controller without clearing its query", async () => {
  await mount();
  const implementation = bridge.request.getMockImplementation()!;
  let fail = true;
  bridge.request.mockImplementation(async (operation, params = {}) => {
    if (operation === "queryNotes" && params.query === "原生重试" && fail) { fail = false; throw new Error("搜索暂时失败"); }
    return implementation(operation, params);
  });
  send("chrome", "search");
  await waitFor(() => expect(surface("search")?.presented).toBe(true));
  send("search", "query", "原生重试");
  await waitFor(() => expect(surface("search")?.error).toBe("搜索暂时失败"));
  send("search", "retry");
  await waitFor(() => expect(surface("search")?.error).toBe(""));
  await waitFor(() => expect(surface("search")?.loading).toBe(false));
  expect(surface("search")?.sections?.[0].fields?.[0].value).toBe("原生重试");
  expect(bridge.request.mock.calls.filter(([operation, params]) => operation === "queryNotes" && params.query === "原生重试")).toHaveLength(2);
});


it("applies and persists both interface themes independently of the native color mode", async () => {
  await mount();
  send("chrome", "settings");
  await waitFor(() => expect(surface("settings")?.kind).toBe("settings"));
  expect(screen.queryByRole("combobox", { name: "界面主题" })).toBeNull();
  const fields = () => surface("settings")!.sections!.flatMap(section => section.fields ?? []);
  expect(fields().find(field => field.id === "interfaceTheme")?.options?.map(choice => choice.title)).toEqual(["轻简", "经典"]);
  const root = document.querySelector<HTMLElement>(".web-app")!;
  send("settings", "theme", "dark");
  for (const id of ["classic", "minimal"]) {
    send("settings", "interfaceTheme", id);
    await waitFor(() => expect(root.dataset.interfaceTheme).toBe(id));
    expect(root.dataset.uiTheme).toBe("dark");
    expect(surface("chrome")?.theme).toBe("dark");
    expect(JSON.parse(localStorage.getItem("memocard-web-appearance-v1")!)).toMatchObject({ interfaceTheme: id, theme: "dark" });
  }
  send("settings", "smallText", "true");
  send("settings", "leading", "1.9");
  await waitFor(() => expect(JSON.parse(localStorage.getItem("memocard.typography.v1")!)).toMatchObject({ size: "14", leading: "1.9" }));
  send("settings", "resetTypography");
  expect(fields().find(field => field.id === "smallText")?.value).toBe("false");
  send("settings", "interfaceTheme", "unknown");
  expect(fields().find(field => field.id === "interfaceTheme")?.value).toBe("minimal");
});

it("follows system appearance in both the Web document and native chrome", async () => {
  localStorage.setItem("memocard-web-appearance-v1", JSON.stringify({ theme: "system", radius: "large" }));
  await mount();
  expect(surface("chrome")?.theme).toBe("system");
  expect(document.querySelector(".web-app")?.getAttribute("data-ui-theme")).toBe("light");
  act(() => { systemDark = true; appearanceListeners.forEach(callback => callback()); });
  await waitFor(() => expect(document.querySelector(".web-app")?.getAttribute("data-ui-theme")).toBe("dark"));
  expect(document.documentElement.dataset.uiTheme).toBe("dark");
  expect(surface("chrome")?.theme).toBe("system");
  send("chrome", "navigation");
  expect(surface("navigation")?.rowRadius).toBe(14);
});

it("keeps the native home layout menu and visible collection on the same default and saved choice", async () => {
  await mount();
  send("chrome", "navigation"); send("navigation", "home");
  await waitFor(() => expect(surface("chrome")?.title).toBe("主页"));
  const list = await screen.findByRole("list", { name: "笔记列表" });
  expect(list.getAttribute("data-layout")).toBe("cards");
  expect(surface("chrome")?.titleMenu?.find(action => action.id === "cards")?.selected).toBe(true);
  send("chrome", "cards");
  await waitFor(() => expect(screen.getByRole("list", { name: "笔记列表" }).getAttribute("data-layout")).toBe("cards"));
  expect(surface("chrome")?.titleMenu?.find(action => action.id === "cards")?.selected).toBe(true);
  expect(localStorage.getItem("memocard:note-layout")).toBe("cards");
  send("chrome", "list");
  await waitFor(() => expect(screen.getByRole("list", { name: "笔记列表" }).getAttribute("data-layout")).toBe("list"));
  expect(surface("chrome")?.titleMenu?.find(action => action.id === "list")?.selected).toBe(true);
});


it("applies type and tag filters from the native sheet with pinyin search and clear", async () => {
  await mount();
  const id = "collection-filters";
  fireEvent.click(screen.getByRole("button", { name: "筛选笔记" }));
  await waitFor(() => expect(surface(id)?.kind).toBe("list"));
  expect(screen.queryByRole("dialog", { name: "筛选笔记" })).toBeNull();
  send(id, "query", "sj");
  await waitFor(() => expect(surface(id)?.sections?.find(section => section.id === "group:S")?.actions?.some(action => action.title === "设计")).toBe(true));
  send(id, "tag:设计");
  send(id, "images");
  await waitFor(() => expect(screen.getByRole("button", { name: "筛选笔记，已选 2 项" })).toBeTruthy());
  send(id, "clear");
  await waitFor(() => expect(surface(id)?.primary?.disabled).toBe(true));
  send(id, "links");
  send(id, "close");
  await waitFor(() => expect(bridge.request.mock.calls.some(([op, args]) => op === "updateNativeSurface" && args?.id === id && args.remove)).toBe(true));
  expect(screen.getByRole("button", { name: "筛选笔记，已选 1 项" })).toBeTruthy();
});

it("changes the visible saved note's typography from its native page menu", async () => {
  await mount();
  fireEvent.click(screen.getByRole("button", {name:"打开 今天的手冲记录"}));
  await screen.findByRole("textbox", {name:"笔记内容"});
  expect(surface("chrome")?.menu?.some(item => item.id === "appearance")).toBe(true);
  send("chrome","appearance");
  send("note-appearance","bodyFont:system-mono");
  send("note-appearance","small");
  const content = document.querySelector(".web-page-content")!;
  await waitFor(() => expect(content.getAttribute("data-note-body-font")).toBe("system-mono"));
  expect(content.getAttribute("data-small-text")).toBe("true");
  send("note-appearance","close");
  send("chrome","appearance");
  expect(surface("note-appearance")?.sections?.find(section => section.id === "bodyFont")?.actions?.find(item => item.id === "bodyFont:system-mono")?.selected).toBe(true);
});

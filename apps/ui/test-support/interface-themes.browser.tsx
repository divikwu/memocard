import { afterEach, expect, test } from "vitest";
import { act, cleanup, fireEvent, render, waitFor, within } from "@testing-library/react";
import { commands, page, userEvent } from "vitest/browser";
import { waitForAnimations } from "./browser-animations";
import type { NotePage, TagPreferenceState } from "@memocard/contracts";
import { App, type AppViewState } from "../src/App";
import { WebAppearanceProvider, WebPaletteStyles } from "../ui/web/WebAppearance";
import { AppearanceCatalogProvider } from "../ui/web/appearance/AppearanceRuntime";
import { preloadWebEditor, renderWebApp } from "../ui/web/WebAppView";
import { createWorkspaceFixture } from "../ui/web/workspace-fixture";
import { appearanceFixture } from "../ui-state-fixtures/appearance-fixture";
import { setStorybookBrowserAssets, setStorybookRequestHandler } from "./bridge";
import { ThemeScope, useThemeScopeProps, type ThemeScopeValue } from "../ui/components/theme-scope";
import { PreviewModeProvider } from "../ui/preview-mode";
import { Button } from "../ui/components/button";
import { TooltipHints } from "../ui/components/tooltip";
import { Popover, PopoverContent, PopoverTitle, PopoverTrigger } from "../ui/components/popover";
import type { ReactNode } from "react";
import type { Editor } from "@tiptap/react";
import { Dialog, DialogContent, DialogTitle } from "../ui/components/dialog";
import { RichMarkdownEditor } from "../ui/business/RichMarkdownEditor";
import { PropertyOptionMenu } from "../ui/business/property-editors";
import { NoteProperties } from "../ui/business/NoteProperties";
import { editorNote } from "./editor-note";
import { Sheet, SheetContent, SheetTitle } from "../ui/components/sheet";
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from "../ui/components/dropdown-menu";
import "../.storybook/preview.css";

afterEach(cleanup);

function ScopeRoot({ children }: { children: ReactNode }) {
  return <div {...useThemeScopeProps()}>{children}</div>;
}
function ScopedPopover({ name, value }: { name: string; value: ThemeScopeValue }) {
  return <ThemeScope value={value}><ScopeRoot><span data-probe={name} style={{ backgroundColor: "var(--color-accent)" }}>{name}</span>
    <Popover open><PopoverTrigger render={<Button />}>{name}入口</PopoverTrigger><PopoverContent aria-label={name}><PopoverTitle>{name}</PopoverTitle><span data-popup-probe={name} style={{ backgroundColor: "var(--color-accent)" }}>配色</span></PopoverContent></Popover>
  </ScopeRoot></ThemeScope>;
}

test("interface theme scopes isolate light/dark palettes across independent stable portal roots", async () => {
  const fixture = (palette: string) => <PreviewModeProvider mode="dark"><WebPaletteStyles value={{ palette: "blue", neutralPalette: "slate" }} />
    <ScopedPopover name="浅色局部" value={{ mode: "light", palette, neutral: "neutral", themeId: "classic" }} />
    <ScopedPopover name="深色局部" value={{ mode: "dark", palette: "lime", neutral: "slate", themeId: "minimal" }} />
  </PreviewModeProvider>;
  const view = render(fixture("blue"));
  const left = await within(document.body).findByRole("dialog", { name: "浅色局部" });
  const right = await within(document.body).findByRole("dialog", { name: "深色局部" });
  const leftPortal = left.closest("[data-appearance-scope]")!;
  const rightPortal = right.closest("[data-appearance-scope]")!;
  const source = (name: string) => getComputedStyle(view.container.querySelector(`[data-probe="${name}"]`)!).backgroundColor;
  const popup = (name: string) => getComputedStyle(document.querySelector(`[data-popup-probe="${name}"]`)!).backgroundColor;
  await waitFor(() => {
    expect(popup("浅色局部")).toBe(source("浅色局部"));
    expect(popup("深色局部")).toBe(source("深色局部"));
    expect(popup("浅色局部")).not.toBe(popup("深色局部"));
    expect(getComputedStyle(left).backgroundColor).toBe("rgb(255, 255, 255)");
    expect(getComputedStyle(right).backgroundColor).not.toBe("rgb(255, 255, 255)");
  });
  const previous = popup("浅色局部");
  view.rerender(fixture("green"));
  await waitFor(() => expect(popup("浅色局部")).not.toBe(previous));
  expect(left.closest("[data-appearance-scope]")).toBe(leftPortal);
  expect(right.closest("[data-appearance-scope]")).toBe(rightPortal);
  expect(popup("浅色局部")).toBe(source("浅色局部"));
});

test.each([["classic", "light"], ["minimal", "light"], ["classic", "dark"], ["minimal", "dark"]])("%s %s mobile settings keep theme surfaces and open navigation from the left", async (theme, colorMode) => {
  await page.viewport(320, 800);
  const key = "memocard-web-appearance-v1";
  const previous = localStorage.getItem(key);
  const previousHash = location.hash;
  localStorage.setItem(key, JSON.stringify({ interfaceTheme: theme, theme: colorMode }));
  history.replaceState(null, "", "#/settings");
  const fixture = await createWorkspaceFixture();
  const release = setStorybookRequestHandler(fixture.request);
  const view = render(<WebAppearanceProvider><App renderView={renderWebApp} /></WebAppearanceProvider>);
  try {
    const canvas = within(view.container);
    await waitFor(() => expect(view.container.querySelector(".web-app")).toHaveAttribute("data-interface-theme", theme));
    const trigger = await canvas.findByRole("button", { name: "打开导航" });
    const body = within(document.body);
    expect(trigger).toHaveAttribute("aria-expanded", "false");
    expect(body.queryByRole("dialog", { name: "笔记导航" })).toBeNull();
    const mode = await canvas.findByRole("group", { name: "颜色模式" }, { timeout: 5000 });
    const card = mode.closest('[data-slot="card"]')!;
    const panel = card.closest(".web-settings-panel")!;
    const main = view.container.querySelector<HTMLElement>(".web-app-scroll")!;
    expect(main.scrollWidth).toBe(main.clientWidth);
    await waitFor(() => {
      const surface = getComputedStyle(main.closest("main")!).backgroundColor;
      expect(getComputedStyle(card).backgroundColor).not.toBe(surface);
      const swatch = document.createElement("span");
      swatch.style.backgroundColor = theme === "minimal" && colorMode === "light"
        ? "var(--color-background-card)"
        : "var(--color-background-grouped)";
      card.append(swatch);
      expect(getComputedStyle(card).backgroundColor).toBe(getComputedStyle(swatch).backgroundColor);
      swatch.remove();
      expect(getComputedStyle(panel).backgroundColor).not.toBe(getComputedStyle(card).backgroundColor);
    });
    await userEvent.click(trigger);
    const drawer = await body.findByRole("dialog", { name: "笔记导航" });
    expect(drawer).toHaveAttribute("data-side", "left");
    await waitFor(() => expect(drawer.getBoundingClientRect().left).toBeCloseTo(0));
    await userEvent.click(within(drawer).getByRole("button", { name: "所有笔记" }));
    await canvas.findByRole("list", { name: "笔记列表" });
    await waitFor(() => expect(body.queryByRole("dialog", { name: "笔记导航" })).toBeNull());
  } finally {
    view.unmount(); release(); history.replaceState(null, "", previousHash || "#/");
    if (previous === null) localStorage.removeItem(key);
    else localStorage.setItem(key, previous);
  }
});

test("minimal theme aligns visible page titles with the all-notes heading", async () => {
  await commands.setReducedMotion("reduce");
  await page.viewport(1440, 1000);
  const previousHash = location.hash;
  const appearanceKey = "memocard-web-appearance-v1";
  const previousAppearance = localStorage.getItem(appearanceKey);
  const layoutKey = "memocard:note-layout";
  const previousLayout = localStorage.getItem(layoutKey);
  localStorage.setItem(appearanceKey, JSON.stringify({ interfaceTheme: "minimal" }));
  localStorage.setItem(layoutKey, "cards");
  history.replaceState(null, "", "#/notes");
  const fixture = await createWorkspaceFixture();
  const release = setStorybookRequestHandler(fixture.request);
  let current!: AppViewState;
  const view = render(<WebAppearanceProvider><App preloadEditor={preloadWebEditor} renderView={state => { current = state; return renderWebApp(state); }} /></WebAppearanceProvider>);
  try {
    const canvas = within(view.container);
    const navigation = await canvas.findByRole("navigation", { name: "顶部导航" }, { timeout: 5000 });
    const search = canvas.getByRole("button", { name: "搜索" });
    const white = "rgb(255, 255, 255)";
    const topButtonColors = () => Array.from(view.container.querySelectorAll(".web-topbar .web-top-icon"), button => getComputedStyle(button).backgroundColor);
    await waitFor(() => expect(topButtonColors()).toEqual([white, white, white]));
    const measureFeedback = async (button: HTMLElement) => {
      const style = () => {
        const { backgroundColor, backgroundImage, translate, transitionProperty, transitionDuration, transitionTimingFunction } = getComputedStyle(button);
        return { backgroundColor, backgroundImage, translate, transitionProperty, transitionDuration, transitionTimingFunction };
      };
      await userEvent.hover(button);
      const hover = style();
      await commands.pressLeftMouseButton();
      try {
        expect(button.matches(":active")).toBe(true);
        const pressed = await waitFor(() => {
          const feedback = style();
          expect(feedback.translate).toBe("0px 1px");
          return feedback;
        });
        return { hover, pressed };
      } finally {
        await userEvent.unhover(button);
        await commands.releaseLeftMouseButton();
        await waitFor(() => expect(style().translate).toBe(hover.translate));
      }
    };
    await commands.setReducedMotion("no-preference");
    const tabFeedback = await measureFeedback(canvas.getByRole("tab", { name: "全部类型" }));
    expect(parseFloat(tabFeedback.pressed.transitionDuration)).toBeGreaterThan(0);
    await commands.setReducedMotion("reduce");
    const activeTab = within(navigation).getByRole("button", { name: "笔记" });
    await userEvent.hover(activeTab);
    const tabFill = getComputedStyle(navigation, "::before").backgroundColor;
    expect(tabFill).toBe(white);
    expect(getComputedStyle(activeTab).backgroundColor).toBe("rgba(0, 0, 0, 0)");
    expect(getComputedStyle(activeTab).backgroundImage).toBe("none");
    await userEvent.unhover(activeTab);
    for (const name of ["新建笔记", "搜索", "更多"]) {
      const button = canvas.getByRole("button", { name });
      await userEvent.hover(button);
      expect(getComputedStyle(button).backgroundColor).toBe(tabFill);
      expect(getComputedStyle(button).backgroundImage).toBe("none");
      await userEvent.unhover(button);
    }
    await userEvent.hover(search);
    const tooltip = await within(document.body).findByRole("tooltip", { name: "搜索" });
    expect(tooltip).toHaveAttribute("data-side", "bottom");
    const hintStyle = getComputedStyle(tooltip);
    expect([hintStyle.fontSize, hintStyle.padding]).toEqual(["14px", "4px 12px"]);
    expect(parseFloat(hintStyle.borderTopLeftRadius) * 2).toBeGreaterThanOrEqual(tooltip.offsetHeight);
    await userEvent.unhover(search);
    search.focus();
    await userEvent.keyboard("{Enter}");
    await within(document.body).findByRole("dialog", { name: "搜索笔记" });
    expect(search).toHaveAttribute("aria-expanded", "true");
    expect(getComputedStyle(search).backgroundColor).toBe(white);
    expect(getComputedStyle(search).backgroundImage).toBe("none");
    await userEvent.keyboard("{Escape}");
    await waitFor(() => expect(search).toHaveAttribute("aria-expanded", "false"));
    search.focus();
    await userEvent.keyboard("{Tab}");
    search.focus();
    await waitFor(() => {
      const { outlineStyle, outlineWidth, outlineOffset } = getComputedStyle(search);
      expect([outlineStyle, outlineWidth, outlineOffset]).toEqual(["solid", "2px", "-2px"]);
    });
    const notes = within(navigation).getByRole("button", { name: "笔记" });
    notes.focus();
    await waitFor(() => {
      const { outlineStyle, outlineWidth, outlineOffset } = getComputedStyle(notes);
      expect([outlineStyle, outlineWidth, outlineOffset]).toEqual(["solid", "2px", "-2px"]);
    });
    const typography = (title: HTMLElement) => {
      const { fontFamily, fontSize, fontWeight, lineHeight } = getComputedStyle(title);
      return { fontFamily, fontSize, fontWeight, lineHeight };
    };
    const pageColor = () => getComputedStyle(view.container.querySelector(".web-app-main")!).backgroundColor;
    const expectedPageColor = pageColor();
    const baseline = typography(await canvas.findByRole("heading", { name: "所有笔记", level: 1 }));
    expect(baseline).toMatchObject({ fontSize: "32px", fontWeight: "700" });
    const measureSegments = async (list: HTMLElement, role: "button" | "tab") => {
      const [selected, inactive] = within(list).getAllByRole(role);
      const styles = (tab: HTMLElement) => {
        const { height, paddingInline, columnGap, fontWeight, backgroundColor, transitionProperty } = getComputedStyle(tab);
        return { height, paddingInline, columnGap, fontWeight, backgroundColor, transitionProperty };
      };
      const atRest = styles(inactive);
      await userEvent.hover(inactive);
      const onHover = styles(inactive);
      await userEvent.unhover(inactive);
      const indicator = role === "button" ? getComputedStyle(list, "::before") : getComputedStyle(await waitFor(() => {
        const element = list.querySelector('[data-slot="tabs-indicator"]:not([hidden])');
        expect(element).not.toBeNull();
        return element!;
      }));
      const { height, padding, columnGap, backgroundColor } = getComputedStyle(list);
      return { height, padding, columnGap, backgroundColor, selected: styles(selected), indicator: indicator.backgroundColor, atRest, onHover };
    };
    await act(async () => { await current.onNavigate("home"); });
    const homeLayout = await measureSegments(await canvas.findByRole("group", { name: "主页布局" }), "button");
    for (const [route, name, bodySelector] of [
      ["notes", "所有笔记", ".ui-note-collection"], ["tags", "标签", ".ui-tag-directory-tabs"],
      ["settings", "设置", ".web-settings-panel"], ["trash", "回收站", ".ui-trash > header + *"],
    ] as const) {
      await act(async () => { await current.onNavigate(route); });
      if (route === "tags") await canvas.findByRole("tablist", { name: "标签视图" }, { timeout: 5000 });
      if (route === "settings") await canvas.findByRole("group", { name: "颜色模式" }, { timeout: 5000 });
      const title = await canvas.findByRole("heading", { name, level: 1 });
      const content = title.closest(".web-page-content")!;
      const body = content.querySelector(bodySelector)!;
      expect(pageColor()).toBe(expectedPageColor);
      expect(typography(title)).toEqual(baseline);
      expect(getComputedStyle(content).paddingBlockStart).toBe("32px");
      expect(body.getBoundingClientRect().top - title.getBoundingClientRect().bottom).toBeCloseTo(16);
      expect(body.getBoundingClientRect().left).toBeCloseTo(title.getBoundingClientRect().left);
      if (route === "tags") {
        expect(body.getBoundingClientRect().width).toBe(1280);
        expect(getComputedStyle(body).rowGap).toBe("12px");
        const tagViews = canvas.getByRole("tablist", { name: "标签视图" });
        expect(await measureSegments(tagViews, "tab")).toEqual(homeLayout);
        const all = within(tagViews).getByRole("tab", { name: "全部" });
        const groups = within(tagViews).getByRole("tab", { name: "标签群组" });
        await userEvent.click(groups);
        expect(canvas.getByRole("tabpanel", { name: "标签群组" })).toBeVisible();
        await userEvent.keyboard("{ArrowLeft}");
        expect(all).toHaveFocus();
        expect(canvas.getByRole("tabpanel", { name: "全部" })).toBeVisible();
        expect(getComputedStyle(body.querySelector(".ui-tag-directory-panel:not([hidden])")!).borderRadius).toBe("16px");
      }
      if (route === "settings") {
        expect(body.getBoundingClientRect().width).toBe(720);
        const header = title.closest("header")!;
        for (const width of [1440, 800]) {
          await page.viewport(width, 1000);
          expect(getComputedStyle(body).padding).toBe("8px 0px");
          expect(getComputedStyle(body).borderRadius).toBe("0px");
          expect(getComputedStyle(content).paddingBlockEnd).toBe("32px");
          const groupCard = body.querySelector('[data-slot="card"]')!;
          expect(getComputedStyle(groupCard).borderRadius).toBe("16px");
          const card = groupCard.getBoundingClientRect();
          const panel = body.getBoundingClientRect();
          const bounds = header.getBoundingClientRect();
          expect(bounds.left).toBeCloseTo(panel.left);
          expect(bounds.right).toBeCloseTo(panel.right);
          expect(bounds.left).toBeCloseTo(card.left);
          expect(bounds.right).toBeCloseTo(card.right);
          expect(title.getBoundingClientRect().left).toBeCloseTo(card.left);
        }
        await page.viewport(1440, 1000);
      }
    }
    for (const route of ["home", "notes"] as const) {
      await act(async () => { await current.onNavigate(route); });
      const noteList = await canvas.findByRole("list", { name: "笔记列表" });
      const collection = noteList.closest(".ui-note-collection")!;
      expect(getComputedStyle(noteList.closest(".web-page-content")!).paddingBlockEnd).toBe(route === "home" ? "48px" : "16px");
      expect(getComputedStyle(collection).rowGap).toBe("12px");
      expect(getComputedStyle(noteList.querySelector(".ui-note-card")!).borderRadius).toBe("16px");
      await userEvent.click(canvas.getByRole("button", { name: "列表布局" }));
      expect(noteList).toHaveAttribute("data-layout", "list");
      expect(getComputedStyle(collection).rowGap).toBe("12px");
      expect(getComputedStyle(noteList).borderRadius).toBe("16px");
      expect(getComputedStyle(noteList.querySelector(".ui-note-list-card")!).borderRadius).toBe("8px");
      await userEvent.click(canvas.getByRole("button", { name: "卡片布局" }));
    }
    await userEvent.click(await canvas.findByRole("button", { name: "打开 今天的手冲记录" }));
    const noteTitle = await canvas.findByRole("textbox", { name: "页面标题" });
    const detailMain = noteTitle.closest(".web-app-main")!;
    expect(getComputedStyle(detailMain).borderRadius).toBe("16px");
    expect(pageColor()).toBe(white);
    expect(topButtonColors()).toEqual([white, white, white, white]);
    expect(getComputedStyle(detailMain.querySelector(".web-app-header")!, "::after").backgroundColor).toBe(pageColor());
    expect(getComputedStyle(detailMain, "::after").backgroundColor).toBe(pageColor());
    expect(typography(noteTitle)).toEqual(baseline);
    const topbar = within(view.container.querySelector<HTMLElement>(".web-topbar")!);
    await commands.setReducedMotion("no-preference");
    for (const name of ["返回笔记列表", "新建笔记", "搜索", "更多"]) {
      const feedback = await measureFeedback(topbar.getByRole("button", { name }));
      expect(feedback.pressed).toEqual({ ...tabFeedback.pressed, backgroundColor: white, backgroundImage: "none" });
    }
    await commands.setReducedMotion("reduce");
    const more = topbar.getByRole("button", { name: "更多" });
    await userEvent.click(more);
    const moreDialog = await within(document.body).findByRole("dialog", { name: "更多" });
    expect(more).toHaveAttribute("aria-expanded", "true");
    expect(getComputedStyle(more).backgroundColor).toBe(white);
    expect(getComputedStyle(more).backgroundImage).toBe("none");
    await userEvent.click(within(moreDialog).getByRole("button", { name: "关闭更多" }));
    await waitFor(() => expect(more).toHaveAttribute("aria-expanded", "false"));
    act(() => window.dispatchEvent(new StorageEvent("storage", { key: appearanceKey, newValue: JSON.stringify({ interfaceTheme: "classic" }), storageArea: localStorage })));
    await waitFor(() => expect(view.container.querySelector(".web-app")).toHaveAttribute("data-workspace-layout", "rail"));
    expect(typography(noteTitle)).toEqual(baseline);
  } finally {
    view.unmount(); release(); history.replaceState(null, "", previousHash || "#/");
    await commands.setReducedMotion("no-preference");
    if (previousAppearance === null) localStorage.removeItem(appearanceKey);
    else localStorage.setItem(appearanceKey, previousAppearance);
    if (previousLayout === null) localStorage.removeItem(layoutKey);
    else localStorage.setItem(layoutKey, previousLayout);
  }
});

test("minimal tag groups support keyboard sorting, narrow columns and tag search", async () => {
  await page.viewport(1440, 1000);
  const previousHash = location.hash;
  const appearanceKey = "memocard-web-appearance-v1";
  const previousAppearance = localStorage.getItem(appearanceKey);
  localStorage.setItem(appearanceKey, JSON.stringify({ interfaceTheme: "minimal" }));
  history.replaceState(null, "", "#/tags");
  const fixture = await createWorkspaceFixture();
  const preferences = await fixture.request<TagPreferenceState>("getTagPreferences");
  await fixture.request("setTagPreferences", { ...preferences, groups: [
    { id: "drinks", name: "饮品", tags: ["生活/咖啡"] },
    { id: "books", name: "书单", tags: ["阅读"] },
  ] });
  const release = setStorybookRequestHandler(fixture.request);
  const view = render(<WebAppearanceProvider><App preloadEditor={preloadWebEditor} renderView={renderWebApp} /></WebAppearanceProvider>);
  try {
    const canvas = within(view.container);
    await canvas.findByRole("navigation", { name: "顶部导航" }, { timeout: 5000 });
    const allPanel = await canvas.findByRole("tabpanel", { name: "全部" });
    await waitFor(() => expect(getComputedStyle(allPanel).padding).toBe("8px"));
    if (matchMedia("(hover: hover) and (pointer: fine)").matches) {
      const chip = await canvas.findByRole("button", { name: "查看标签 生活/咖啡 的笔记" });
      const chipMenu = canvas.getByRole("button", { name: "标签操作 生活/咖啡" });
      expect(getComputedStyle(chip).paddingInlineEnd).toBe("12px");
      expect(getComputedStyle(chipMenu).opacity).toBe("0");
      const compactWidth = chip.getBoundingClientRect().width;
      await userEvent.hover(chip);
      await waitFor(() => expect(getComputedStyle(chipMenu).opacity).toBe("1"));
      expect(chip.getBoundingClientRect().width).toBeGreaterThan(compactWidth);
      await userEvent.unhover(chip);
      await waitFor(() => expect(chip.getBoundingClientRect().width).toBeCloseTo(compactWidth));
      chip.focus();
      await userEvent.keyboard("{Tab}");
      expect(chipMenu).toHaveFocus();
      await waitFor(() => expect(getComputedStyle(chipMenu).opacity).toBe("1"));
    }
    await userEvent.click(await canvas.findByRole("tab", { name: "标签群组" }, { timeout: 5000 }));
    const groupsPanel = await canvas.findByRole("tabpanel", { name: "标签群组" });
    expect(getComputedStyle(groupsPanel).padding).toBe("8px");
    const search = canvas.getByRole("textbox", { name: "搜索标签" });
    const create = canvas.getByRole("button", { name: "新建" });
    const tabs = canvas.getByRole("tablist", { name: "标签视图" });
    const body = within(document.body);
    expect(search.parentElement?.parentElement).toBe(create.parentElement);
    expect(tabs.parentElement).toBe(create.parentElement?.parentElement);
    expect(canvas.queryByRole("button", { name: /新建(群组|标签)/ })).toBeNull();
    const restingFill = getComputedStyle(create).backgroundImage;
    search.focus();
    await userEvent.hover(create);
    const menu = await body.findByRole("menu", { name: "新建" });
    await waitForAnimations(create);
    expect(search).toHaveFocus();
    const hoverFill = getComputedStyle(create).backgroundImage;
    expect(hoverFill).not.toBe(restingFill);
    const labelAction = within(menu).getByRole("menuitem", { name: "新建标签" });
    await userEvent.hover(labelAction);
    await waitForAnimations(create);
    expect(getComputedStyle(create).backgroundImage).toBe(hoverFill);
    await userEvent.click(labelAction);
    const labelDraft = await canvas.findByRole("textbox", { name: "标签名称" });
    await waitFor(() => expect(labelDraft).toHaveFocus());
    await userEvent.keyboard("{Escape}");
    await waitFor(() => expect(labelDraft).not.toBeInTheDocument());
    await waitFor(() => expect(getComputedStyle(create).backgroundImage).toBe(restingFill));
    await page.viewport(480, 844);
    await waitFor(() => expect(view.container.querySelector(".web-app")).toHaveAttribute("data-workspace-layout", "drawer"));
    const dock = within(canvas.getByLabelText("标签操作", { selector: "footer" }));
    expect(getComputedStyle(view.container.querySelector(".ui-tag-directory-tabs")!).rowGap).toBe("12px");
    const mobileSearch = dock.getByRole("textbox", { name: "搜索标签" });
    const mobileCreate = dock.getByRole("button", { name: "新建" });
    const searchWidth = mobileSearch.getBoundingClientRect().width;
    await userEvent.click(mobileSearch);
    await waitFor(() => expect(mobileSearch.getBoundingClientRect().width).toBeGreaterThan(searchWidth + 8));
    expect(mobileCreate.getBoundingClientRect().top).toBeCloseTo(mobileSearch.getBoundingClientRect().top);
    await page.viewport(1440, 1000);
    await canvas.findByRole("navigation", { name: "顶部导航" });
    await userEvent.type(canvas.getByRole("textbox", { name: "搜索标签" }), "咖啡");
    const table = await canvas.findByRole("table", { name: "群组标签列表" });
    const grouped = within(table);
    expect(grouped.queryByRole("rowgroup", { name: "书单" })).toBeNull();
    const drinks = within(grouped.getByRole("rowgroup", { name: "饮品" }));
    const action = drinks.getByRole("button", { name: "标签操作 生活/咖啡" });
    expect(getComputedStyle(action).opacity).toBe("1");
    const name = grouped.getByRole("button", { name: "名称" });
    const count = grouped.getByRole("button", { name: "笔记数" });
    const countColumn = grouped.getByRole("columnheader", { name: "笔记数" });
    expect(count.querySelector("svg")).not.toBeNull();
    expect(grouped.getByRole("columnheader", { name: "操作" }).querySelector(".sr-only")).toBeNull();
    name.focus();
    await userEvent.keyboard("{Tab}");
    await waitFor(() => {
      expect(count).toHaveFocus();
      expect(getComputedStyle(count).outlineOffset).toBe("-2px");
    });
    await userEvent.keyboard("{Enter}");
    expect(countColumn).toHaveAttribute("aria-sort", "ascending");
    action.focus();
    await waitFor(() => expect(getComputedStyle(action).outlineOffset).toBe("-2px"));
    for (const width of [1440, 1002, 390, 320]) {
      await page.viewport(width, 844);
      const expectedLayout = width >= 768 ? "topbar" : "drawer";
      await waitFor(() => expect(view.container.querySelector(".web-app")).toHaveAttribute("data-workspace-layout", expectedLayout));
      const currentSearch = canvas.getByRole("textbox", { name: "搜索标签" });
      if (expectedLayout === "topbar") {
        const create = canvas.getByRole("button", { name: "新建" });
        expect(create.getBoundingClientRect().top).toBeCloseTo(tabs.getBoundingClientRect().top);
        expect(create.getBoundingClientRect().left).toBeGreaterThan(tabs.getBoundingClientRect().right);
        expect(currentSearch.getBoundingClientRect().top).toBeCloseTo(create.getBoundingClientRect().top);
      } else {
        expect(currentSearch.getBoundingClientRect().height).toBeGreaterThanOrEqual(44);
      }
      const column = countColumn.getBoundingClientRect();
      const button = count.getBoundingClientRect();
      expect(column.width).toBe(80);
      expect(column.height).toBe(36);
      expect(getComputedStyle(count).paddingInlineStart).toBe("4px");
      expect(button.left).toBeGreaterThanOrEqual(column.left);
      expect(button.right).toBeLessThanOrEqual(column.right);
      const label = document.createRange();
      label.selectNode(count.firstChild!);
      expect(label.getBoundingClientRect().left).toBeGreaterThanOrEqual(button.left + 3.5);
      const icon = count.querySelector("svg")!.getBoundingClientRect();
      expect(icon.width).toBe(16);
      expect(icon.right).toBeLessThanOrEqual(button.right - 3.5);
      expect(action.closest("tr")!.getBoundingClientRect().height).toBe(36);
      expect(document.documentElement.scrollWidth).toBeLessThanOrEqual(width + 1);
    }
    await userEvent.click(canvas.getByRole("button", { name: "清空标签搜索" }));
    expect(grouped.getByRole("rowgroup", { name: "书单" })).toBeVisible();
    await userEvent.click(canvas.getByRole("tab", { name: "全部" }));
    canvas.getByRole("button", { name: "新建" }).focus();
    await userEvent.keyboard("{Enter}");
    const groupAction = await body.findByRole("menuitem", { name: "新建群组" });
    await userEvent.click(groupAction);
    expect(await canvas.findByRole("textbox", { name: "群组名称" })).toBeVisible();
    expect(canvas.getByRole("tab", { name: "标签群组", selected: true })).toBeVisible();
  } finally {
    view.unmount(); release(); history.replaceState(null, "", previousHash || "#/");
    if (previousAppearance === null) localStorage.removeItem(appearanceKey);
    else localStorage.setItem(appearanceKey, previousAppearance);
  }
});

test.each(["home", "notes"])("returns to a paged %s card collection and reopens the body before revalidation", async route => {
  const previousHash = location.hash;
  const layoutKey = "memocard:note-layout";
  const previousLayout = localStorage.getItem(layoutKey);
  localStorage.setItem(layoutKey, "cards");
  history.replaceState(null, "", `#/${route}`);
  await page.viewport(1100, 660);
  const fixture = await createWorkspaceFixture();
  const target = fixture.snapshot().notes[0];
  const image = document.createElement("canvas");
  image.width = 24;
  const png = await new Promise<Blob>(resolve => image.toBlob(blob => resolve(blob!), "image/png"));
  const releaseAssets = setStorybookBrowserAssets({"assets/cover.png":png});
  const first = Array.from({length:36}, (_, index) => ({...target, id:`first-${index}`, title:`第一屏 ${index}`}));
  let hold = false;
  let releaseReads!: () => void;
  const gate = new Promise<void>(resolve => { releaseReads = resolve; });
  const release = setStorybookRequestHandler(async (op, args) => {
    if (op === "queryNotes") {
      const page = await fixture.request<NotePage>(op, args);
      return {...page, notes:args.cursor ? [{...target, cardPreview:{images:["memocard-asset://vault/assets/cover.png"]}}] : first, nextCursor:args.cursor ? null : "second"};
    }
    if (hold && ["getNote", "getNoteProperties", "getPropertyLayout"].includes(op)) await gate;
    return fixture.request(op, args);
  });
  const view = render(<WebAppearanceProvider><App /></WebAppearanceProvider>);
  try {
    const canvas = within(view.container);
    await userEvent.click(await canvas.findByRole("button", {name:"加载更多"}));
    const card = await canvas.findByRole("button", {name:`打开 ${target.title?.trim() || "新内容"}`});
    const row = card.closest("li")!;
    // Keep a reference to the mounted preview, including its image element.
    const cover = await waitFor(() => { const img = row.querySelector<HTMLImageElement>("img:not([data-cover-preview])"); expect(img).not.toBeNull(); return img!; });
    const scroll = view.container.querySelector<HTMLElement>("#web-main-content")!;
    card.scrollIntoView({block:"center"});
    await waitFor(() => expect(cover.naturalWidth).toBe(24));
    await waitFor(() => expect(scroll.scrollTop).toBeGreaterThan(100));
    const top = scroll.scrollTop;
    await userEvent.click(card);
    const body = await canvas.findByRole("textbox", {name:"笔记内容"});
    expect(body).toBeVisible();
    await waitFor(() => expect(body.textContent?.trim()).toBeTruthy());
    const originalText = body.textContent;
    expect(canvas.queryByRole("list", {name:"笔记列表"})).toBeNull();
    const breadcrumbs = canvas.getByRole("navigation", {name:"当前位置"});
    await userEvent.click(within(breadcrumbs).getByRole("button", {name:route === "home" ? "主页" : "所有笔记"}));
    await waitFor(() => expect(card).toBeVisible());
    expect(row.querySelector("img:not([data-cover-preview])")).toBe(cover);
    expect(scroll.scrollTop).toBeCloseTo(top, 0);
    expect(canvas.getByRole("list", {name:"笔记列表"}).children).toHaveLength(37);
    hold = true;
    await userEvent.click(card);
    const reopened = await canvas.findByRole("textbox", {name:"笔记内容"});
    await waitFor(() => expect(reopened.textContent).toBe(originalText));
    expect(canvas.queryByRole("status", {name:"正在读取内容"})).toBeNull();
    expect(canvas.queryByRole("status", {name:"正在读取属性"})).toBeNull();
  } finally {
    releaseReads(); view.unmount(); release(); releaseAssets();
    history.replaceState(null, "", previousHash || "#/");
    if (previousLayout === null) localStorage.removeItem(layoutKey); else localStorage.setItem(layoutKey, previousLayout);
  }
}, 20_000);

test("interface theme fixture extends CSS and layout independently without replacing the editor", async () => {
  const previousHash = location.hash;
  const appearanceKey = "memocard-web-appearance-v1";
  const previousAppearance = localStorage.getItem(appearanceKey);
  localStorage.setItem(appearanceKey, JSON.stringify({ interfaceTheme: "minimal" }));
  history.replaceState(null, "", "#/notes");
  await page.viewport(1440, 1000);
  const fixture = await createWorkspaceFixture(); const release = setStorybookRequestHandler(fixture.request);
  let current!: AppViewState;
  const view = render(<AppearanceCatalogProvider catalog={appearanceFixture}><WebAppearanceProvider><App preloadEditor={preloadWebEditor} renderView={state => { current = state; return renderWebApp(state); }} /></WebAppearanceProvider></AppearanceCatalogProvider>);
  try {
    const canvas = within(view.container);
    const navigation = await canvas.findByRole("navigation", { name: "顶部导航" }, { timeout: 5000 });
    const logo = canvas.getByRole("button", { name: "MemoCard，返回主页" }).querySelector("img")!;
    expect(logo.getBoundingClientRect()).toMatchObject({ width: 32, height: 32 });
    await userEvent.click(await canvas.findByRole("button", { name: "打开 今天的手冲记录" }));
    const editor = await canvas.findByRole("textbox", { name: "笔记内容" });
    const detailNav = canvas.getByRole("navigation", { name: "顶部导航" });
    const change = async (interfaceTheme: string) => {
      act(() => window.dispatchEvent(new StorageEvent("storage", { key: appearanceKey, newValue: JSON.stringify({ interfaceTheme }), storageArea: localStorage })));
      await waitFor(() => expect(view.container.querySelector(".web-app")).toHaveAttribute("data-interface-theme", interfaceTheme));
    };
    await change("paper");
    expect(canvas.getByRole("textbox", { name: "笔记内容" })).toBe(editor);
    expect(canvas.getByRole("button", { name: "返回笔记列表" })).toBeVisible();
    expect(canvas.getByRole("navigation", { name: "顶部导航" })).toBe(detailNav);
    expect(navigation).toBe(detailNav);
    const detailBounds = view.container.querySelector(".web-app-shell")!.getBoundingClientRect();
    expect(detailBounds).toMatchObject({ width: 1024, left: 208, top: 68 });
    await userEvent.click(within(detailNav).getByRole("button", { name: "标签" }));
    await canvas.findByRole("region", { name: "标签目录" });
    await change("minimal");
    await change("paper");
    const paperNav = canvas.getByRole("navigation", { name: "顶部导航" });
    expect(within(paperNav).getByRole("button", { name: "标签" })).toHaveAttribute("aria-current", "page");
    expect(view.container.querySelector(".web-top-logo img")!.getBoundingClientRect()).toMatchObject({ width: 28, height: 28 });
    await act(async () => { await current.onNavigate("notes"); });
    await canvas.findByRole("heading", { name: "所有笔记", level: 1 });
    const collectionBounds = view.container.querySelector(".web-page-content")!.getBoundingClientRect();
    expect(collectionBounds.width).toBe(1024);
    expect(collectionBounds.left).toBe(208);
    await userEvent.click(await canvas.findByRole("button", { name: "打开 今天的手冲记录" }));
    await canvas.findByRole("textbox", { name: "笔记内容" });
    const reopenedEditor = canvas.getByRole("textbox", { name: "笔记内容" });
    const reopenedHash = location.hash;
    await change("experimental");
    await canvas.findByRole("navigation", { name: "测试布局" });
    expect(canvas.getByRole("textbox", { name: "笔记内容" })).toBe(reopenedEditor);
    expect(location.hash).toBe(reopenedHash);
    await page.viewport(390, 844);
    await waitFor(() => expect(current.isMobile).toBe(true));
    await waitFor(() => expect(view.container.querySelector(".web-app")).toHaveAttribute("data-workspace-layout", "drawer"));
    expect(view.container.querySelector(".web-app")).toHaveAttribute("data-interface-theme", "experimental");
    expect(canvas.getByRole("textbox", { name: "笔记内容" })).toBe(reopenedEditor);
  } finally {
    view.unmount(); release(); history.replaceState(null, "", previousHash || "#/");
    if (previousAppearance === null) localStorage.removeItem(appearanceKey);
    else localStorage.setItem(appearanceKey, previousAppearance);
  }
}, 30_000);


test("real editor menus and property confirmation inherit a local dialog scope", async () => {
  await appearanceFixture.themes.paper.loadStyles();
  await page.viewport(1024, 900);
  let editor!: Editor;
  const view = render(<PreviewModeProvider mode="light"><ThemeScope value={{ themeId: "paper", palette: "green", neutral: "slate" }}>
    <Dialog open><DialogContent data-ui-theme="dark"><DialogTitle>局部编辑器</DialogTitle>
      <span data-testid="local-delete-color" style={{ color: "var(--color-icon-red)" }} />
      <RichMarkdownEditor value="A scoped paragraph" notePath="scope.md" disabled={false} onChange={() => {}} onSave={() => {}} onError={() => {}} onEditorReady={value => { if (value) editor = value; }} />
      <PropertyOptionMenu name="测试" kind="标签" color="default" disabled={false} normalizeName={name => name} onChangeName={async () => {}} onChangeColor={() => {}} deleteDescription="作用域确认" />
    </DialogContent></Dialog>
  </ThemeScope></PreviewModeProvider>);
  const body = within(document.body);
  try {
    const content = await body.findByRole("textbox", { name: "笔记内容" });
    await userEvent.click(content);
    act(() => { editor.chain().focus().setTextSelection(1).run(); });
    const grip = body.getByRole("button", { name: "内容块操作" });
    await userEvent.click(grip);
    const menu = await body.findByRole("menu", { name: "内容块操作菜单" });
    expect(getComputedStyle(menu).borderRadius).toBe("12px");
    for (const item of menu.querySelectorAll<HTMLElement>('[role^="menuitem"]')) {
      expect(getComputedStyle(item).height).toBe("32px");
      expect(getComputedStyle(item).fontWeight).toBe("400");
    }
    const scope = menu.closest("[data-appearance-scope]")!;
    expect(scope.getAttribute("data-ui-theme")).toBe("dark");
    expect(scope.getAttribute("data-interface-theme")).toBe("paper");
    expect(scope.getAttribute("data-web-palette")).toBe("green");
    expect(getComputedStyle(menu).getPropertyValue("--workspace-max-width").trim()).toBe("64rem");
    expect(getComputedStyle(menu).backgroundColor).not.toBe("rgb(255, 255, 255)");
    const deleteBlock = within(menu).getByRole("menuitem", { name: "删除" });
    const deleteColor = getComputedStyle(body.getByTestId("local-delete-color")).color;
    expect(getComputedStyle(deleteBlock).color).toBe(deleteColor);
    expect(getComputedStyle(deleteBlock.querySelector("svg")!).color).toBe(deleteColor);
    // Escape can arrive on the grip before the popup takes focus.
    grip.focus();
    expect(grip).toHaveFocus();
    expect(menu).toBeVisible();
    fireEvent.keyDown(grip, { key: "Escape" });
    await waitFor(() => {
      expect(menu).not.toBeInTheDocument();
      expect(content).toHaveFocus();
    });
    await userEvent.click(body.getByRole("button", { name: "管理标签 测试" }));
    await userEvent.click(await body.findByRole("menuitem", { name: "删除标签" }));
    const confirmation = await body.findByRole("alertdialog");
    const confirmationScope = confirmation.closest("[data-appearance-scope]")!;
    expect(confirmationScope.getAttribute("data-ui-theme")).toBe("dark");
    expect(confirmationScope.getAttribute("data-interface-theme")).toBe("paper");
    // Nested AlertDialog intentionally shares its parent Dialog backdrop.
    expect(document.querySelector('[data-slot="dialog-overlay"]')?.closest("[data-appearance-scope]")?.getAttribute("data-ui-theme")).toBe("dark");
    expect(getComputedStyle(confirmation).backgroundColor).not.toBe("rgb(255, 255, 255)");
    await userEvent.click(within(confirmation).getByRole("button", { name: "取消" }));
    await waitFor(() => expect(body.queryByRole("alertdialog")).toBeNull());
    expect(body.getByRole("dialog", { name: "局部编辑器" })).toBeVisible();
    expect(body.getByRole("textbox", { name: "笔记内容" })).toBe(content);
  } finally { view.unmount(); }
}, 30_000);


for (const local of ["light", "dark"] as const) test(`local ${local} interaction colors ignore the opposite document mode`, async () => {
  const parent = local === "light" ? "dark" : "light";
  await page.viewport(1024, 900);
  const view = render(<PreviewModeProvider mode={parent}><ThemeScope value={{ mode: parent, themeId: "classic", palette: "blue", neutral: "neutral" }}><TooltipHints>
    <Dialog open><DialogContent data-ui-theme={local}><DialogTitle>独立明暗</DialogTitle>
      <Button variant="outline" data-ui-tooltip="作用域提示">提示目标</Button>
      <DropdownMenu><DropdownMenuTrigger render={<Button />}>局部菜单</DropdownMenuTrigger><DropdownMenuContent><DropdownMenuItem>局部操作</DropdownMenuItem></DropdownMenuContent></DropdownMenu>
      <span data-testid="expected-tooltip-color" style={{ color: local === "light" ? "var(--color-on-dark)" : "var(--color-on-light)" }} />
      <span data-testid="expected-menu-color" style={{ color: local === "light" ? "var(--color-text-accent)" : "var(--color-text-primary)" }} />
    </DialogContent></Dialog>
  </TooltipHints></ThemeScope></PreviewModeProvider>);
  const body = within(document.body);
  const button = await body.findByRole("button", { name: "提示目标" });
  const resting = getComputedStyle(button).backgroundColor;
  if (local === "light") expect(resting).not.toBe("rgba(0, 0, 0, 0)");
  else expect(resting).toBe("rgba(0, 0, 0, 0)");
  await userEvent.hover(button);
  const tooltip = await body.findByRole("tooltip");
  expect(tooltip.closest("[data-appearance-scope]")?.getAttribute("data-ui-theme")).toBe(local);
  expect(getComputedStyle(tooltip).color).toBe(getComputedStyle(body.getByTestId("expected-tooltip-color")).color);
  await userEvent.click(body.getByRole("button", { name: "局部菜单" }));
  const item = await body.findByRole("menuitem", { name: "局部操作" });
  item.focus();
  await waitFor(() => expect(getComputedStyle(item).color).toBe(getComputedStyle(body.getByTestId("expected-menu-color")).color));
  view.unmount();
});

test("delegated sheet hints retain inherited font inputs and follow a live layout change", async () => {
  await page.viewport(1024, 900);
  const fixture = (layoutId: string) => <PreviewModeProvider mode="light"><ThemeScope value={{ mode: "light", themeId: "classic", layoutId, style: { "--ui-preview-body": "Arial", "--ui-preview-heading": "Arial", "--ui-preview-radius": "8px" } as React.CSSProperties }}><TooltipHints>
    <ThemeScope value={{ style: { "--ui-preview-body": "monospace", "--ui-preview-heading": "monospace", "--ui-preview-radius": "22px" } as React.CSSProperties }}>
      <Sheet open><SheetContent style={{ bottom: 0 }}><SheetTitle>独立字体</SheetTitle><Button data-ui-tooltip="继承字体提示">Sheet 提示目标</Button></SheetContent></Sheet>
    </ThemeScope>
  </TooltipHints></ThemeScope></PreviewModeProvider>;
  const view = render(fixture("sidebar"));
  const target = await within(document.body).findByRole("button", { name: "Sheet 提示目标" });
  await userEvent.hover(target);
  const tooltip = await within(document.body).findByRole("tooltip");
  const portal = tooltip.closest("[data-appearance-scope]");
  expect(getComputedStyle(target).fontFamily).toBe("monospace");
  expect(getComputedStyle(tooltip).fontFamily).toBe("monospace");
  view.rerender(fixture("drawer"));
  await waitFor(() => expect(portal?.getAttribute("data-workspace-layout")).toBe("drawer"));
  expect(tooltip.closest("[data-appearance-scope]")).toBe(portal);
});

for (const mode of ["light", "dark"] as const) test(`property selector header follows its local ${mode} scope inside the opposite global mode`, async () => {
  await page.viewport(1280, 900);
  const release = setStorybookRequestHandler(async operation => {
    if (operation === "getStatus") return { vaultId: "property-theme-scope", capabilities: [] };
    if (operation === "getPropertyLabels") return { labels: {}, contentHash: "labels" };
    if (operation === "getPropertyLayout") return { order: [], visibility: {}, contentHash: "layout" };
    if (operation === "listTags") return { tags: [] };
    throw new Error(`Unexpected property theme operation: ${operation}`);
  });
  const view = render(<PreviewModeProvider mode={mode === "light" ? "dark" : "light"}><ThemeScope value={{ mode }}><ScopeRoot>
    <main style={{ maxWidth: 720, marginInline: "auto", padding: 60 }}>
      <span data-testid="expected-header" style={{ backgroundColor: `var(--color-neutral-${mode === "light" ? "100" : "900"})` }}>局部主题</span>
      <NoteProperties note={editorNote} tags={[]} canEdit busy={false} savedProperties={{ contentHash: editorNote.contentHash, writable: true, tagProperty: { name: "tags", type: "list", value: ["现有"], editable: true }, properties: [] }} onApply={async () => { throw new Error("Opening must not save"); }} />
    </main>
  </ScopeRoot></ThemeScope></PreviewModeProvider>);
  try {
    await userEvent.click(await within(view.container).findByRole("button", { name: "编辑标签" }));
    const popup = await within(document.body).findByRole("dialog", { name: "编辑标签" });
    await within(popup).findByRole("combobox");
    expect(getComputedStyle(popup.closest('[data-appearance-scope]')!).colorScheme).toBe(mode);
    expect(getComputedStyle(popup.querySelector('.note-tag-editor')!).backgroundColor).toBe(getComputedStyle(within(view.container).getByTestId("expected-header")).backgroundColor);
  } finally { view.unmount(); release(); }
});

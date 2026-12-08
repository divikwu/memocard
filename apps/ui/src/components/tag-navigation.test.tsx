// @vitest-environment jsdom
import { cleanup, render as renderUI, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import type { ReactElement } from "react";
import { SidebarProvider } from "@ui/components/sidebar";
import { TagNavigation } from "@ui/business/tag-navigation";
import { TagColorProvider } from "@/TagColorProvider";
import TagColorStyles from "@ui/business/TagColorStyles";
import { setTagColor } from "@/tag-colors";
const render = (ui: ReactElement) => renderUI(<SidebarProvider>{ui}</SidebarProvider>);
const props = { vaultId: "vault-a", tags: [{ name: "工作", count: 2 }, { name: "工作/设计", count: 1 }, { name: "生活", count: 1 }], selected: null, onSelect: vi.fn() };
beforeEach(() => { localStorage.clear(); vi.stubGlobal("matchMedia", () => ({ matches: false, addEventListener() {}, removeEventListener() {} })); vi.stubGlobal("ResizeObserver", class { observe() {} unobserve() {} disconnect() {} }); });
afterEach(() => { cleanup(); vi.unstubAllGlobals(); });
it("keeps palettes available per vault without coloring sidebar tags", async () => {
  setTagColor("vault-a", "工作/设计", "green");
  setTagColor("vault-b", "工作/设计", "red");
  const ui = (vaultId: string) => <TagColorProvider vaultId={vaultId}><TagColorStyles /><TagNavigation {...props} vaultId={vaultId} /></TagColorProvider>;
  const view = render(ui("vault-a"));
  await waitFor(() => expect(document.querySelector("style[data-tag-colors]")?.textContent).toContain("--tag-green-bg"));
  expect(screen.getByRole("button", { name: "工作/设计" }).hasAttribute("data-tag")).toBe(false);
  view.rerender(<SidebarProvider>{ui("vault-b")}</SidebarProvider>);
  await waitFor(() => expect(document.querySelector("style[data-tag-colors]")?.textContent).toContain("--tag-red-bg"));
  expect(document.querySelector("style[data-tag-colors]")?.textContent).not.toContain("--tag-green-bg");
});
it("keeps legacy tag icons without showing pinned shortcuts", () => {
  localStorage.setItem("memocard:tags:vault-a", JSON.stringify({pinned:["Work"], icons:{Work:"🎨"}}));
  render(<TagNavigation {...props} tags={[{name:"work",count:2}]} />);
  expect(screen.queryByRole("navigation", {name:"置顶标签"})).toBeNull();
  expect(screen.getByRole("button", {name:"work"}).textContent).toContain("🎨");
});
it("selects nested tags and saves icons without a tag search control", async () => {
  const user = userEvent.setup();
  render(<TagNavigation {...props} />);
  expect(screen.queryByRole("button", { name: "搜索标签" })).toBeNull();
  expect(screen.queryByRole("textbox", { name: "搜索标签" })).toBeNull();
  expect(screen.getByRole("button", { name: "生活" })).toBeTruthy();
  await user.click(screen.getByRole("button", { name: "工作/设计" }));
  expect(props.onSelect).toHaveBeenLastCalledWith("工作/设计");
  await user.click(screen.getByRole("button", { name: "标签操作 工作/设计" }));
  await user.click(await screen.findByRole("menuitem", { name: "编辑名称/图标" }));
  await waitFor(() => expect(document.activeElement).toBe(screen.getByRole("textbox", { name: "标签名称" })));
  expect(screen.getByRole("button", { name: "更换图标" }).textContent).toBe("");
  expect(screen.queryByRole("button", { name: "使用图标 🎨" })).toBeNull();
  await user.click(screen.getByRole("button", { name: "更换图标" }));
  expect(screen.getByRole("region", { name: "标签图标选项" })).toBeTruthy();
  await user.click(screen.getByRole("tab", { name: "Emoji" }));
  expect(screen.getByRole("button", { name: "清除图标" }).hasAttribute("disabled")).toBe(true);
  await user.type(screen.getByRole("textbox", { name: "搜索 Emoji" }), "🎨");
  await user.click(await screen.findByRole("button", { name: /调色板/ }));
  await waitFor(() => expect(screen.queryByRole("region", { name: "标签图标选项" })).toBeNull());
  expect(screen.getByRole("dialog", { name: "编辑标签" })).toBeTruthy();
  await user.keyboard("{Escape}");
  await waitFor(() => expect(screen.queryByLabelText("编辑标签")).toBeNull());
  expect(screen.getByRole("button", { name: "工作/设计" }).textContent).toContain("🎨");
  cleanup();
  render(<TagNavigation {...props} />);
  expect(screen.getByRole("button", { name: "工作/设计" }).textContent).toContain("🎨");
});

it("renames with Enter before saving display preferences", async () => {
  const onRename = vi.fn().mockResolvedValue(undefined);
  const user = userEvent.setup();
  render(<TagNavigation {...props} onRename={onRename} />);
  await user.click(screen.getByRole("button", { name: "标签操作 工作" }));
  await user.click(await screen.findByRole("menuitem", { name: "编辑名称/图标" }));
  await user.clear(screen.getByRole("textbox", { name: "标签名称" }));
  await user.type(screen.getByRole("textbox", { name: "标签名称" }), "职业");
  await user.keyboard("{Enter}");
  expect(onRename).toHaveBeenCalledWith("工作", "职业");
});

it("keeps source order and includes all legacy names in the tag list", async () => {
  const tags = [
    { name: "zebra", count: 4 },
    { name: "zebra/second", count: 2 },
    { name: "missing/child", count: 7 },
    { name: "alpha", count: 1 },
    { name: "zebra/first", count: 3 },
    { name: "missing/child/deeper", count: 5 },
  ];
  localStorage.setItem("memocard:tags:vault-a", JSON.stringify({ pinned: ["missing/child", "zebra/first", "stale"] }));
  render(<TagNavigation {...props} tags={tags} selected="zebra/first" />);
  const navigation = within(screen.getByRole("navigation", { name: "标签" }));
  const paths = new Set(tags.map(tag => tag.name));
  expect(navigation.getAllByRole("button").map(button => button.getAttribute("aria-label")).filter(label => paths.has(label || ""))).toEqual(tags.map(tag => tag.name));
  expect(navigation.getByRole("button", { name: "missing/child" })).toBeTruthy();
  const user = userEvent.setup();
  await user.click(navigation.getByRole("button", { name: "missing/child/deeper" }));
  expect(props.onSelect).toHaveBeenLastCalledWith("missing/child/deeper");
});

it("reads the tag collection linearly and reuses the index when only selection changes", () => {
  let reads = 0;
  const tags = new Proxy(Array.from({ length: 80 }, (_, index) => ({ name: `tag-${index}`, count: index })), {
    get(target, key, receiver) {
      if (typeof key === "string" && /^\d+$/.test(key)) reads++;
      return Reflect.get(target, key, receiver);
    },
  });
  const view = render(<TagNavigation {...props} tags={tags} />);
  expect(reads).toBeLessThanOrEqual(tags.length * 3);
  const afterMount = reads;
  view.rerender(<SidebarProvider><TagNavigation {...props} tags={tags} selected="tag-1" /></SidebarProvider>);
  expect(screen.getByRole("button", { name: "tag-1" }).getAttribute("aria-current")).toBe("page");
  expect(reads).toBe(afterMount);
});

it("uses the latest selection callback when unchanged branches are reused", async () => {
  const user = userEvent.setup();
  const previous = vi.fn(), latest = vi.fn();
  const view = render(<TagNavigation {...props} onSelect={previous} />);
  const tag = screen.getByRole("button", {name: "工作"});
  await user.click(tag);
  expect(previous).toHaveBeenCalledTimes(1);
  view.rerender(<SidebarProvider><TagNavigation {...props} onSelect={latest} /></SidebarProvider>);
  await user.click(tag);
  expect(latest).toHaveBeenCalledWith("工作");
  expect(previous).toHaveBeenCalledTimes(1);
});

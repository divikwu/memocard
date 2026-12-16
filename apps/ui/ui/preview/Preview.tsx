import { useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import { HugeiconsIcon } from "@hugeicons/react";
import AlertCircleIcon from "@hugeicons/core-free-icons/AlertCircleIcon";
import ArrowLeft02Icon from "@hugeicons/core-free-icons/ArrowLeft02Icon";
import ArrowRight01Icon from "@hugeicons/core-free-icons/ArrowRight01Icon";
import ArrowRight02Icon from "@hugeicons/core-free-icons/ArrowRight02Icon";
import InboxIcon from "@hugeicons/core-free-icons/InboxIcon";
import Image02Icon from "@hugeicons/core-free-icons/Image02Icon";
import RefreshIcon from "@hugeicons/core-free-icons/RefreshIcon";
import RoboticIcon from "@hugeicons/core-free-icons/RoboticIcon";
import { mascots } from "../../mascot-fixtures/catalog";
import { scenarios } from "./scenarios";
import { Badge } from "../components/badge";
import { Button } from "../components/button";
import { Card, CardContent, CardDescription, CardFooter, CardHeader } from "../components/card";
import { Select, SelectContent, SelectGroup, SelectItem, SelectLabel, SelectTrigger, SelectValue } from "../components/select";
import { cn } from "../lib/utils";
import { TooltipHints } from "../components/tooltip";
import { PreviewModeProvider } from "../preview-mode";
import { PreviewHeader } from "./PreviewHeader";
import "../preview-appearance.css";
import "./preview.css";

const categories = [
  { id: "errors", title: "异常状态", description: "检查连接与加载、草稿恢复、保存冲突和错误反馈。", icon: AlertCircleIcon, scenarios: scenarios.filter(item => item.group !== "空状态") },
  { id: "empty", title: "空状态", description: "检查空笔记库、搜索无结果和筛选无结果。", icon: InboxIcon, scenarios: scenarios.filter(item => item.group === "空状态") },
];
const viewportItems = [{ value: "desktop", label: "桌面 · 自适应" }, { value: "mobile", label: "窄屏 · 375px" }];
const delayItems = [{ value: "0", label: "正常读取" }, { value: "2000", label: "慢速读取 · 2s" }];

function readLocation() {
  const params = new URLSearchParams(window.location.search);
  const selected = scenarios.find(item => item.id === params.get("scenario"));
  const category = selected ? categories.find(item => item.scenarios.includes(selected)) : categories.find(item => item.id === params.get("category"));
  return {
    category,
    scenario: category?.scenarios.find(item => item.id === selected?.id) ?? category?.scenarios[0],
    theme: params.get("theme") === "dark" ? "dark" as const : "light" as const,
    viewport: params.get("viewport") === "mobile" ? "mobile" : "desktop",
    delay: params.get("delay") === "2000" ? "2000" : "0",
  };
}

function Preview() {
  const [location, setLocation] = useState(readLocation);
  const [revision, setRevision] = useState(0);
  const { category, scenario, theme, viewport, delay } = location;
  useEffect(() => {
    const update = () => setLocation(readLocation());
    window.addEventListener("popstate", update);
    return () => window.removeEventListener("popstate", update);
  }, []);
  function update(next: Partial<typeof location>) {
    const value = { ...location, ...next };
    const params = new URLSearchParams();
    if (value.category) params.set("category", value.category.id);
    if (value.scenario) params.set("scenario", value.scenario.id);
    params.set("theme", value.theme);
    if (value.viewport === "mobile") params.set("viewport", value.viewport);
    if (value.delay !== "0") params.set("delay", value.delay);
    window.history.pushState(null, "", `/?${params}`);
    setLocation(value);
  }
  const index = category && scenario ? category.scenarios.indexOf(scenario) : 0;
  const frameUrl = scenario ? `/client.html?scenario=${scenario.id}&theme=${theme}&delay=${delay}` : "";
  const scenarioItems = category?.scenarios.map((item, i) => ({ value: item.id, label: `${String(i + 1).padStart(2, "0")} · ${item.label}` })) ?? [];
  return <PreviewModeProvider mode={theme}><TooltipHints>
    <div className={cn("ui-theme ui-preview", category ? "ui-preview-workbench" : "ui-preview-home")} data-ui-theme={theme}>
      <PreviewHeader theme={theme} onToggleTheme={() => update({ theme: theme === "light" ? "dark" : "light" })} back={!!category} title={category ? `${category.title}验收` : undefined} />
      {category && scenario ? <>
        <section className="ui-preview-controls" aria-labelledby="ui-preview-title">
          <div className="ui-preview-navigation" role="group" aria-label="场景导航">
            <Button variant="outline" size="icon" aria-label="上一项" data-ui-tooltip="上一项" disabled={index === 0} onClick={() => update({ scenario: category.scenarios[index - 1] })}><HugeiconsIcon icon={ArrowLeft02Icon} strokeWidth={2} aria-hidden="true" /></Button>
            <Button variant="outline" size="icon" aria-label="下一项" data-ui-tooltip="下一项" disabled={index === category.scenarios.length - 1} onClick={() => update({ scenario: category.scenarios[index + 1] })}><HugeiconsIcon icon={ArrowRight02Icon} strokeWidth={2} aria-hidden="true" /></Button>
            <Button variant="outline" size="icon" aria-label="重置场景" data-ui-tooltip="重置场景" onClick={() => setRevision(value => value + 1)}><HugeiconsIcon icon={RefreshIcon} strokeWidth={2} aria-hidden="true" /></Button>
          </div>
          <div className="ui-preview-toolbar">
            <div className="ui-preview-scenario-select">
              <Select items={scenarioItems} value={scenario.id} onValueChange={id => { const next = category.scenarios.find(item => item.id === id); if (next) update({ scenario: next }); }}>
                <SelectTrigger aria-label="验收场景" className="w-full min-w-0"><SelectValue><span className="truncate" data-ui-tooltip={scenario.label} data-ui-tooltip-overflow>{scenarioItems[index]?.label}</span></SelectValue></SelectTrigger>
                <SelectContent align="start" className="ui-preview-scenario-menu">
                  {[...new Set(category.scenarios.map(item => item.group))].map(group => <SelectGroup key={group}><SelectLabel>{group}</SelectLabel>{category.scenarios.map((item, i) => item.group === group ? <SelectItem key={item.id} value={item.id}>{scenarioItems[i].label}</SelectItem> : null)}</SelectGroup>)}
                </SelectContent>
              </Select>
            </div>
            <Select items={viewportItems} value={viewport} onValueChange={value => { if (value) update({ viewport: value }); }}><SelectTrigger aria-label="预览尺寸" className="ui-preview-viewport-select"><SelectValue /></SelectTrigger><SelectContent>{viewportItems.map(item => <SelectItem value={item.value} key={item.value}>{item.label}</SelectItem>)}</SelectContent></Select>
            <Select items={delayItems} value={delay} onValueChange={value => { if (value) update({ delay: value }); }}><SelectTrigger aria-label="读取速度" className="ui-preview-delay-select"><SelectValue /></SelectTrigger><SelectContent>{delayItems.map(item => <SelectItem value={item.value} key={item.value}>{item.label}</SelectItem>)}</SelectContent></Select>
          </div>
        </section>
        <main className="ui-preview-stage" aria-label="MemoCard UI 场景预览">
          <iframe key={`${scenario.id}:${revision}:${viewport}:${theme}:${delay}`} title={`模拟场景：${scenario.label}`} className={cn("ui-preview-frame", viewport === "mobile" && "ui-preview-frame-mobile")} sandbox="allow-scripts allow-same-origin allow-modals" src={frameUrl} />
        </main>
      </> : <main className="ui-preview-content ui-preview-home-content">
        <div className="space-y-2"><h1 className="text-balance text-2xl font-medium">UI 验收</h1><p className="text-pretty text-sm text-secondary">选择状态，检查界面和操作。</p></div>
        <nav aria-label="验收页面" className="ui-preview-category-grid">
          {categories.map(item => <a key={item.id} href={`/?category=${item.id}&theme=${theme}`} aria-label={`${item.title}，${item.scenarios.length} 个场景`} className="ui-preview-category-link ui-card-hover-shadow ui-card-hover-scale">
            <Card size="sm" className="h-full gap-4 shadow-none">
              <CardHeader><div className="flex min-w-0 items-center gap-3"><span className="ui-preview-category-icon"><HugeiconsIcon icon={item.icon} strokeWidth={2} aria-hidden="true" /></span><h2 className="text-balance text-base font-medium">{item.title}</h2><Badge variant="secondary" className="ml-auto tabular-nums">{item.scenarios.length} 个场景</Badge></div></CardHeader>
              <CardContent><CardDescription className="text-pretty leading-relaxed">{item.description}</CardDescription></CardContent>
              <CardFooter className="mt-auto justify-between border-t text-sm font-medium"><span>开始验收</span><HugeiconsIcon icon={ArrowRight01Icon} strokeWidth={2} aria-hidden="true" className="size-4" /></CardFooter>
            </Card>
          </a>)}
          <a href={`/mascots.html?theme=${theme}`} aria-label={`吉祥物，${mascots.length} 个角色`} className="ui-preview-category-link ui-card-hover-shadow ui-card-hover-scale">
            <Card size="sm" className="h-full gap-4 shadow-none"><CardHeader><div className="flex min-w-0 items-center gap-3"><span className="ui-preview-category-icon"><HugeiconsIcon icon={RoboticIcon} strokeWidth={2} aria-hidden="true" /></span><h2 className="text-balance text-base font-medium">吉祥物</h2><Badge variant="secondary" className="ml-auto tabular-nums">{mascots.length} 个角色</Badge></div></CardHeader><CardContent><CardDescription className="text-pretty leading-relaxed">预览各个角色的鼠标跟随和点击反应。</CardDescription></CardContent><CardFooter className="mt-auto justify-between border-t text-sm font-medium"><span>打开预览</span><HugeiconsIcon icon={ArrowRight01Icon} strokeWidth={2} aria-hidden="true" className="size-4" /></CardFooter></Card>
          </a>
          <a href={`/illustrations.html?theme=${theme}`} aria-label="空状态插画" className="ui-preview-category-link ui-card-hover-shadow ui-card-hover-scale">
            <Card size="sm" className="h-full gap-4 shadow-none">
              <CardHeader><div className="flex min-w-0 items-center gap-3"><span className="ui-preview-category-icon"><HugeiconsIcon icon={Image02Icon} strokeWidth={2} aria-hidden="true" /></span><h2 className="text-balance text-base font-medium">空状态插画</h2></div></CardHeader>
              <CardContent><CardDescription className="text-pretty leading-relaxed">单独查看插画与悬停动效。</CardDescription></CardContent>
              <CardFooter className="mt-auto justify-between border-t text-sm font-medium"><span>查看插画</span><HugeiconsIcon icon={ArrowRight01Icon} strokeWidth={2} aria-hidden="true" className="size-4" /></CardFooter>
            </Card>
          </a>
        </nav>
      </main>}
    </div>
  </TooltipHints></PreviewModeProvider>;
}

const root = createRoot(document.getElementById("root")!);
root.render(<Preview />);
if (import.meta.hot) import.meta.hot.dispose(() => root.unmount());

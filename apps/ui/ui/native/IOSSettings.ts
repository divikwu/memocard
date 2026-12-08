import type { AppViewState } from "../../src/App";
import { errorMessage } from "../../src/bridge";
import { useIOSSurface, type NativeField, type NativeSection } from "../../src/ios-native";
import { defaults, options } from "../../src/features/typography/preferences";
import { typographyChoiceLabel, typographyLabels } from "../../src/features/typography/setting-choices";
import { useTypography } from "../../src/features/typography/TypographyProvider";
import { getPreviewRadius, PREVIEW_RADII } from "../preview-appearance";
import { usePreviewFontStatus } from "../preview-mode";
import { useWebAppearance, WEB_NEUTRALS, WEB_PALETTES } from "../web/WebAppearance";
import { useAppearanceCatalog, useWorkspaceAppearance } from "../web/appearance/AppearanceRuntime";
import { fontPreset, noteFontChoices } from "../web/note-appearance";

const indexDate = new Intl.DateTimeFormat("zh-CN", { month: "long", day: "numeric", hour: "2-digit", minute: "2-digit" });

export function IOSSettings({ state: s }: { state: AppViewState }) {
  const appearance = useWebAppearance();
  const runtime = useWorkspaceAppearance();
  const catalog = useAppearanceCatalog();
  const fonts = usePreviewFontStatus();
  const typography = useTypography();
  const coverage = s.status?.connected ? s.status.coverage : null;
  const indexedAt = coverage?.indexedAt ? new Date(coverage.indexedAt) : null;
  const vault: NativeSection = {
    id: "vault", title: "笔记库",
    actions: [{ id: "choose", title: s.status?.connected ? "切换笔记库" : "打开笔记库", subtitle: s.status?.vaultName || "尚未连接", disabled: s.working || !s.sidebar.canChooseVault },
      ...(s.needsPermission ? [{ id: "reauthorize", title: "重新授权文件夹", disabled: s.working }] : []),
      ...(s.error && s.retryableError ? [{ id: "refresh", title: "重试", disabled: !s.canRefresh }] : [])],
    fields: coverage ? [
      { id: "indexed", title: "已索引笔记", value: String(coverage.indexed) },
      { id: "pending", title: "待读取文件", value: String(coverage.pending) },
      { id: "issues", title: "需要处理的文件", value: String(coverage.issues) },
      { id: "indexedAt", title: "最近索引时间", value: indexedAt ? Number.isFinite(indexedAt.valueOf()) ? indexDate.format(indexedAt) : "时间未知" : "—" },
    ] : [],
    message: [s.selectionNotice, s.error && errorMessage(s.error), s.notice].filter(Boolean).join("\n") || undefined,
  };
  const sections: NativeSection[] = [vault];
  const changes = new Map<string, (value: string) => void>();
  function picker<T extends string>(id: string, title: string, value: T, choices: readonly { value: T; label: string }[], change: (next: T) => void): NativeField {
    changes.set(id, next => {
      const choice = choices.find(option => option.value === next);
      if (choice) change(choice.value);
    });
    return { id, title, value, options: choices.map(choice => ({ id: choice.value, title: choice.label })) };
  }
  if (appearance && runtime) {
    const { value, onChange } = appearance;
    const themes = Object.entries(catalog.themes).map(([id, theme]) => ({ value: id, label: theme.label }));
    if (!Object.hasOwn(catalog.themes, value.interfaceTheme)) themes.push({ value: value.interfaceTheme, label: "暂不可用" });
    const radii = PREVIEW_RADII.some(option => option.value === value.radius) ? PREVIEW_RADII : [getPreviewRadius(value.radius), ...PREVIEW_RADII];
    const heading = value.headingFont === "inherit" ? value.bodyFont : value.headingFont;
    sections.push({
      id: "appearance", title: "外观", fields: [
        picker("interfaceTheme", "界面主题", value.interfaceTheme, themes, runtime.select),
        picker("theme", "颜色模式", value.theme, [{ value: "light", label: "浅色" }, { value: "dark", label: "深色" }, { value: "system", label: "跟随系统" }], theme => onChange({ ...value, theme })),
        picker("palette", "主题色", value.palette, WEB_PALETTES, palette => onChange({ ...value, palette })),
        picker("neutralPalette", "中性色", value.neutralPalette, WEB_NEUTRALS, neutralPalette => onChange({ ...value, neutralPalette })),
        picker("radius", "圆角", value.radius, radii.map(option => ({ value: option.value, label: option.title })), radius => onChange({ ...value, radius })),
        picker("headingFont", "标题字体", fontPreset(heading), noteFontChoices, headingFont => onChange({ ...value, headingFont })),
        picker("bodyFont", "正文字体", fontPreset(value.bodyFont), noteFontChoices, bodyFont => onChange({ ...value, headingFont: heading, bodyFont })),
      ], actions: [
        ...(runtime.error ? [{ id: "retryTheme", title: "重试加载界面主题" }] : []),
        ...(fonts.status === "failed" ? [{ id: "retryFont", title: "重试加载字体" }] : []),
        { id: "resetAppearance", title: "恢复默认外观" },
      ], message: [
        appearance.persistenceError && "外观设置未能保存。",
        runtime.error && "界面主题加载失败。", runtime.applied.themeFallback && "当前使用兼容外观。",
        fonts.status === "failed" && "字体加载失败，正在使用回退字体。",
      ].filter(Boolean).join("\n") || undefined,
    });
  }
  sections.push({
    id: "typography", title: "内容风格", fields: [
      { id: "smallText", title: "小字号", kind: "toggle", value: String(typography.value.size === "14") },
      ...(["measure", "leading", "flow"] as const).map(key => picker(key, typographyLabels[key], typography.value[key],
        options[key].map(value => ({ value, label: typographyChoiceLabel(key, value, typography.value.size) })),
        next => typography.save({ ...typography.value, [key]: next }))),
    ], actions: [{ id: "resetTypography", title: "恢复默认内容风格" }], message: typography.error || undefined,
  });
  useIOSSurface("settings", { kind: "settings", title: "设置", presented: true, loading: s.loading && !s.status, sections }, (action, next) => {
    if (next !== undefined) {
      if (action === "smallText" && (next === "true" || next === "false")) typography.save({ ...typography.value, size: next === "true" ? "14" : "16" });
      else changes.get(action)?.(next);
      return;
    }
    switch (action) {
      case "choose": if (s.sidebar.canChooseVault && !s.working) s.sidebar.onSelectVault(false); break;
      case "reauthorize": s.sidebar.onReauthorize(); break;
      case "refresh": s.onRefresh(); break;
      case "resetAppearance":
        appearance?.resetAppearance();
        if (typography.value.size !== defaults.size) typography.save({ ...typography.value, size: defaults.size });
        break;
      case "resetTypography": typography.save({ ...defaults }); break;
      case "retryTheme": runtime?.retry(); break;
      case "retryFont": fonts.retry(); break;
    }
  });
  return null;
}

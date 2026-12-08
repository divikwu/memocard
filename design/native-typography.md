# 原生排版工程说明

Web 的现行排版见 [Typography](typography.md)。iOS 系统文字继续采用 SwiftUI / UIKit 和 Dynamic Type，不用 Noto Sans Web 字体替换系统导航、搜索输入或菜单字体。

## 原生字号与单位

MemoCard 的 iOS 界面文字默认使用 **16 pt 字号**和系统行高。笔记正文阅读、正文编辑和快速输入由 TextKit 使用默认 **24 pt 段落行高**。标题与正文用字重或字形区分。属性、笔记正文和快速输入的标签胶囊默认高 **24 pt**。iOS 标签胶囊的左右内边距各为 **8 pt**。字号、段落行高和胶囊高度随系统 Dynamic Type 缩放。标签的可见高度与控件的点击范围分别设置。

[IOSTypography](../apps/apple/Sources/IOSAppearance.swift) 提供 SwiftUI、UIKit 和 TextKit 共用的尺寸。系统键盘、系统菜单及文件选择器采用 iOS 自身的排版。

相邻标签胶囊的水平边缘间距为 **4 pt**，适用于属性、筛选、标签目录及宽屏笔记列表。正文和快速输入中由一个普通空格分隔的行内标签也使用此间距。属性标签和快速输入中的标签自动换行后，在默认字号下留 **4 pt** 上下间距。

「设置 → 内容风格」控制笔记正文。单篇笔记可在「页面操作 → 外观和布局 → 内容风格」分别指定边距和行距，两项均默认跟随全局设置。左右边距可选窄 **12 pt**、标准 **16 pt**、宽 **24 pt**，宽屏将含边距的内容列居中并限制在 **720 pt**。默认字号下，自动换行的行高为紧凑 **22 pt**、标准 **24 pt**、宽松 **28 pt**，普通段落间距统一为 **12 pt**。阅读与原位编辑共用这些尺寸，行高与段距随 Dynamic Type 缩放。

## 源码与索引

- [NativeChrome.swift](../apps/apple/Sources/NativeChrome.swift)：系统导航、操作菜单、原生搜索/快速记录外壳和 Preview。
- [NativeDesignedPanel.swift](../apps/apple/Sources/NativeDesignedPanel.swift)：搜索结果、输入区和原生自定义内容的现有字体/间距。
- 编辑器正文由 TextKit 排版，全局与单笔记设置可选择字体家族。[IOSEditor](../apps/apple/Sources/IOSEditor.swift)
- [typography-usage.generated.json](typography-usage.generated.json)：当前源码扫描得到的 Swift 文字表达式和位置。`pnpm typography:build` 更新，`pnpm typography:check` 检查漂移。

局部 `.system(size:)`、条件字号和 `lineSpacing` 是现有实现，不能据扫描索引提升为全局字号角色。Swift `lineSpacing` 是额外行距，不等于 CSS 完整行高；系统 `.headline`、`.caption` 等保持平台语义。

## 外观与验证

iOS 通过 IOSAppearance 管理颜色模式、界面主题和字体。原生面板可使用构建时采样的 RGBA 颜色。预览颜色和默认圆角由 [独立 sampler](../apps/ui/ui/native/palette.html) 生成，不能以原生尺寸 JSON 的旧圆角值替代当前主题采样。

执行 `pnpm palette:build`、`pnpm test:palette`、`pnpm test:native-surfaces` 和相应 iOS 构建。Xcode Preview、模拟器原生界面与真机分别验证。系统文字放大、输入法、键盘、辅助技术和真实设备未验收时单独注明，不用 Web 浏览器结果代替。

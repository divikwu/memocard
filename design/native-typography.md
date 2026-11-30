# 原生排版工程说明

Web 的现行排版见 [Typography](typography.md)。iOS 系统文字继续采用 SwiftUI / UIKit 和 Dynamic Type，不用 Noto Sans Web 字体替换系统导航、搜索输入或菜单字体。

## 原生字号与单位

MemoCard 的 iOS 界面文字默认使用 **16 pt 字号**和系统行高。笔记正文阅读、正文编辑和快速输入由 TextKit 使用默认 **24 pt 段落行高**。标题与正文用字重或字形区分。属性、笔记正文和快速输入的标签胶囊默认高 **24 pt**，左右内边距各 **6 pt**。字号、段落行高和胶囊高度随系统 Dynamic Type 缩放。标签的可见高度与控件的点击范围分别设置。

[IOSTypography](../apps/apple/Sources/IOSAppearance.swift) 提供 SwiftUI、UIKit 和 TextKit 共用的尺寸。系统键盘、系统菜单及文件选择器采用 iOS 自身的排版。

属性标签的同行间距为 **6 pt**。行内标签用一个普通空格分隔时，同行间距也是 **6 pt**。上述标签自动换行后的上下间距在默认字号下为 **4 pt**。正文阅读时，纯文字和带标签的段落自动换行后均留 **4 pt** 间距（默认字号）。正文阅读和编辑中的手动回车使用「外观和布局」中的段落间距。

## 源码与索引

- [NativeChrome.swift](../apps/apple/Sources/NativeChrome.swift)：系统导航、操作菜单、原生搜索/快速记录外壳和 Preview。
- [NativeDesignedPanel.swift](../apps/apple/Sources/NativeDesignedPanel.swift)：搜索结果、输入区和原生自定义内容的现有字体/间距。
- 编辑器正文由 TextKit 排版，全局与单笔记设置可选择字体家族。[IOSEditor](../apps/apple/Sources/IOSEditor.swift)
- [typography-usage.generated.json](typography-usage.generated.json)：当前源码扫描得到的 Swift 文字表达式和位置。`pnpm typography:build` 更新，`pnpm typography:check` 检查漂移。

局部 `.system(size:)`、条件字号和 `lineSpacing` 是现有实现，不能据扫描索引提升为全局字号角色。Swift `lineSpacing` 是额外行距，不等于 CSS 完整行高；系统 `.headline`、`.caption` 等保持平台语义。

## 外观与验证

iOS 通过 IOSAppearance 管理颜色模式、界面主题和字体。原生面板可使用构建时采样的 RGBA 颜色。预览颜色和默认圆角由 [独立 sampler](../apps/ui/ui/native/palette.html) 生成，不能以原生尺寸 JSON 的旧圆角值替代当前主题采样。

执行 `pnpm palette:build`、`pnpm test:palette`、`pnpm test:native-surfaces` 和相应 iOS 构建。Xcode Preview、模拟器原生界面与真机分别验证。系统文字放大、输入法、键盘、辅助技术和真实设备未验收时单独注明，不用 Web 浏览器结果代替。

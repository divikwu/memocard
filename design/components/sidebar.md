# 侧栏规格

当前 Web 侧栏由 [sidebar.tsx](../../apps/ui/ui/business/sidebar.tsx)、[标签导航](../../apps/ui/ui/business/tag-navigation.tsx)、[树行](../../apps/ui/ui/business/sidebar-tree-item.tsx)和[sidebar.css](../../apps/ui/ui/business/sidebar.css)维护。iPhone 使用 [SwiftUI 底部导航](../../apps/apple/Sources/NativeChrome.swift) 切换主页、所有笔记和标签，第三个图标打开全库搜索，通过「更多」访问笔记库、设置和置顶标签。iPad 使用 [NativeSidebar](../../apps/apple/Sources/NativeSidebar.swift) 与 UIKit 推移容器，两端共享业务含义而保留平台度量。

## 当前度量

| 项目 | 桌面 Web / macOS | H5 | iPad 侧栏 |
| --- | --- | --- | --- |
| 行最小高度 | 随行盒增长 | 44px | 44pt，支持动态字体 |
| 主导航图标 / 置顶标签图标 | 16px / 16px | 20px / 16px | 20pt / 16pt，随文字缩放 |
| 主导航文字 / 标签文字 | 14px / 14px | 16px / 14px | 系统字体 16pt / 14pt |
| Logo | 32px | 32px | 32pt |
| 主导航图文间距 | 8px | 12px | 12pt |
| 选中行圆角 | 主题圆角 | 主导航胶囊，标签使用主题圆角 | 主导航胶囊，标签使用主题圆角 |

## 状态与行为

H5 和 iPad 的抽屉宽度均为视口的 85%，最大宽度分别为 360px 和 360pt。品牌右侧的下箭头打开笔记库菜单。主页、所有笔记、日历和标签固定在上方，日历显示为禁用。下方可折叠的置顶标签按用户顺序排列，支持完整路径、图标与 Emoji。标签目录从「标签」进入，类型和多标签筛选从「所有笔记」进入。

iPad 支持边缘滑动展开、点击主页面或侧滑收起，以及 VoiceOver 退出。屏幕可用高度不足时，整栏可滚动。

当前 Storybook 为 [business/sidebar](../../apps/ui/ui/stories/business-sidebar.stories.tsx) 与[基础 sidebar](../../apps/ui/ui/stories/luma-sidebar.stories.tsx)，默认/选中/禁用/展开/长名/层级/加载等场景使用生产实现。Debug 原生 palette 和默认圆角由当前 CSS 采样，不拥有另一套主题。

## Web 界面主题

Web 设置的「界面主题」提供「经典」和「轻简」，默认使用「轻简」。「颜色模式」独立控制浅色、深色或跟随系统。两套桌面导航适用于宽度至少 768px 的 Web，窄屏共用抽屉，原生端沿用原来的导航。

「经典」使用 60px 的[左侧图标栏](../../apps/ui/ui/web/WebRailNavigation.tsx)。主页、新建、搜索、笔记和标签居中，笔记库和设置在底部。进入详情后，页头菜单提供导航和搜索。内容区从窗口顶部开始并独立滚动，左右由 `padding-inline` 留白。

「轻简」使用[顶部导航](../../apps/ui/ui/web/WebTopNavigation.tsx)。主页、笔记和标签居中，新建、搜索和更多在右侧。「更多」抽屉包含笔记库操作、设置、草稿和回收站。详情页保留顶部导航和返回入口。

两套桌面主题都在首页输入框下方显示带数量的草稿入口，并在笔记列表右下角用 Toast 提醒。关闭提醒后，仍可从首页或笔记库抽屉查看草稿。组件适配自 [shadcn/ui Base Luma Toast](https://ui.shadcn.com/docs/components/base/toast)。

# 组件归属

Web、H5、macOS WebView 和本机服务使用 `apps/ui/src/main.tsx` 及其构建产物 `apps/ui/dist`。iOS 从 `apps/apple/Sources/MemoCardApp.swift` 进入原生界面。

| 表面 | 当前实现 | 共享契约 | 平台职责与验证 |
| --- | --- | --- | --- |
| 桌面 Web / 本机 Web / macOS 导航与页面 | `ui/components`、`ui/business`、`ui/web` | 主题、导航、草稿、保存、查询和文件桥接 | DOM、键盘、焦点、悬停和响应式；Storybook、产品浏览器及 macOS App |
| H5 | 同一组 Web 视图 | 同一业务控制器与本机偏好 | Sheet、触摸关闭、软键盘与 safe area；窄屏浏览器和真实设备 |
| iOS 自定义侧栏 | [NativeSidebar](../apps/apple/Sources/NativeSidebar.swift) 与 UIKit 推移容器 | 原生尺寸基准、Hugeicons 与操作标识 | 系统字体缩放、命中区、安全区和手势；Xcode Preview、Simulator、真机 |
| iOS 导航、菜单、草稿、确认框 | [NativeChrome](../apps/apple/Sources/NativeChrome.swift)、[IOSWorkspace](../apps/apple/Sources/IOSWorkspace.swift) | Swift 笔记库会话和原生页面状态 | SwiftUI / UIKit 控件、材质、焦点、确认和系统选择器 |
| iOS 搜索 / 快速记录 | [NativeDesignedPanel](../apps/apple/Sources/NativeDesignedPanel.swift) 与 [IOSPanels](../apps/apple/Sources/IOSPanels.swift) | 当前库的查询、版本化草稿和保存逻辑 | 原生输入、键盘、系统相册与模拟器流程 |
| PC / H5 笔记编辑器、集合、属性、回收站、排版 | 当前 `ui/business` + `src` 共享内核 | Markdown、撤销、版本检查、附件、属性与恢复 | 浏览器与 Mac WebView 复用 |
| iOS 编辑、集合、属性与恢复 | [IOSEditor](../apps/apple/Sources/IOSEditor.swift)、[IOSLibraryViews](../apps/apple/Sources/IOSLibraryViews.swift)、[IOSProperties](../apps/apple/Sources/IOSProperties.swift) | MemoCardCore 文件格式与版本检查 | TextKit 输入、SwiftUI 阅读和系统文件协调 |

## 数据、外观与预览

业务内核与存储桥继续保存在 `apps/ui/src`，不能把该目录当作可整体删除的视图目录。iOS 的经典和轻简由 IOSAppearance 实现，原生面板复用构建时采样的主题色值。

外观和内容风格按设备/来源存储；标签偏好、固定和正式笔记各按既有协议维护。主题生成和文档索引不写用户数据。系统控件不消费 Web 菜单的内部尺寸或阴影。

Storybook 与状态 Preview 用显式内存 fixture；原生 Preview 使用隔离 Host，禁止加载真实 WebView、vault 或服务。真实浏览器沙盒、Simulator probe 与用户 QA 库验收分别报告。

现行维护见[设计入口](README.md)、[组件维护表](component-inventory.md)和[清理记录](ui-retirement-2026-10-25.md)。[iOS 客户端说明](../docs/IOS_NATIVE_CHROME.md)记录各端功能差异、数据兼容和模拟器验收。

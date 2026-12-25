# 记忆卡 · MemoCard

个人使用的 iPhone、iPad 和 Web Markdown 笔记应用。Mac 上通过浏览器使用，独立菜单栏服务提供本机 Web 和 MCP 读写。正文与图片保存在用户授权的文件夹，可通过 iCloud Drive 同步。


现已支持直接打开 Obsidian / 普通 Markdown 文件夹：无 YAML 的笔记、原目录、库内图片、正文标签和基础 Wikilink。仅改正文时保留原属性与注释。兼容范围和验收边界见 [Obsidian 共用说明](docs/OBSIDIAN_COMPATIBILITY.md)。新建库采用普通 Markdown，旧 MemoCard 库继续兼容。

**当前是 M0/M1 平台验证版，不是已完成的首版。** 真实 iPhone 安装和双端 iCloud 同步关卡通过前，不启动依赖它的数据功能阶段。用户另行授权的 UI 重设计与本机外观设置已落地。当前能创建/打开笔记库、输入 Markdown、导入图片、保存草稿、搜索和通过 MCP 读取、新建、带版本检查的修改、移入回收站与恢复。SQLite、冲突解决、统计、笔记库备份恢复和 Becoming 项目脚本尚未交付。

iPhone 和 iPad 使用 SwiftUI、UIKit / TextKit 与共享 Swift 文件核心。iPhone 底栏提供主页、所有笔记、搜索、目的地切换和独立的「＋」快速记录入口。iPad 使用推移侧栏。卡片、列表、标签、筛选、设置、Markdown 编辑与预览、草稿和回收站均由原生界面呈现。最低部署版本为 iOS 17。各端功能差异、保存语义及模拟器验证见 [iOS 原生客户端](docs/IOS_NATIVE_CHROME.md)。

iOS 从相册添加实况照片后，在正文中长按可播放，双指张开可临时放大。轻点照片可进入全屏，在全屏中可双指缩放、拖动查看细节，也可在放大后长按播放。Web 打开同一笔记后，点击带「实况」标记的照片即可播放。Markdown 引用 JPEG 封面，原始照片、配对 MOV 和网页用的 MP4 一起保存在 `assets/*.livephoto/` 目录中。迁移笔记时请复制整个附件目录。

Web 与 H5 界面使用 **shadcn Luma / UI SDK + Tailwind CSS 4**，保留 Sidebar-10 页面骨架。`apps/ui/src/main.tsx` 是唯一生产入口，`ui` 保存当前视图与控件，`src` 保存共享业务、文件/宿主桥接和编辑器内核；Web、H5 与本机服务消费 `apps/ui/dist`。默认浅色、黑白强调色、Neutral、Noto Sans 与 8px 圆角；设置支持明暗/系统、8 种强调色、2 种中性色、字体与圆角、独立的正文风格。已有旧字体/圆角偏好兼容保留，常规新选项以当前设置页为准。迁移范围和验证限制见 [旧 UI 清理记录](design/ui-retirement-2026-10-25.md)。

唯一执行依据：[PROJECT_PLAN.md](PROJECT_PLAN.md)。当前证据与限制：[实施状态](docs/IMPLEMENTATION_STATUS.md)。

侧栏「搜索」或 `⌘ / Ctrl + K` 打开全库搜索弹窗，按标题与正文搜索当前笔记库，不受标签、快捷筛选或当前页面限制。结果按更新时间分组，窗口宽度达到 1024px 且高度达到 480px 时显示静态内容预览；用上下键选择、回车打开笔记、`Esc` 关闭。触控设备提供「取消」按钮。关闭搜索保留原页面和未保存的编辑。列表内的搜索框仍只筛选当前视图。

主页默认按更新时间显示笔记，可切换「已固定」及卡片 / 列表布局。固定与取消固定仅在笔记详情右上角操作。固定记录保存在笔记库的 `.memocard/pins.json`，不改正文或笔记更新时间；通过 MemoCard 重命名时保留固定状态。普通 Markdown 库按路径共享固定记录，外部移动文件不会自动迁移固定记录。

主页快速输入支持多行文字、标签和图片；点击「记录」或使用 `⌘ / Ctrl + Enter` 正式保存。成功后清空输入并回到最近更新第一页，失败时保留内容。桌面端未提交内容仅在当前页面内保留，不自动保存草稿；当前页面在移动端和桌面端布局之间切换时保留正在输入的内容；移动端（宽度小于 768px）将文字、标签和已选图片路径保存为按笔记库隔离的本机临时草稿，刷新或重新打开相同应用/浏览器入口可恢复，正式记录成功后清除。临时草稿独立于笔记详情的草稿列表，不跨设备或浏览器入口同步，清除应用/浏览器网站数据会移除；存储失败时提示并保留当前输入。仅选标签不会创建空笔记，未填写标题时沿用「新内容」。图片选择后写入附件目录，点击「记录」后才写入笔记。笔记详情编辑器仍支持本机草稿恢复。

快速记录输入区复用页面正文的行内标签样式与补全，保留 Markdown 原文和可编辑光标。标签以正文为准：选择或新建标签会在光标处插入 `#标签`，正文输入 `#` 可搜索已有标签或创建新标签；标签选择器与正文同步增删，输入区不再重复显示已选标签条。旧草稿的独立标签会补入正文，保存时不再重复写入标签属性。仅有标签时仍需补充内容或图片后才能记录。

移动端打开已有笔记时不自动聚焦标题或正文，点击后仍可直接编辑；新建笔记保留输入聚焦。H5 详情显示等待保存、保存中、已保存到本机及失败/冲突状态，不代表其他设备已完成同步；iOS App 详情仅显示保存失败和冲突提示，自动保存及草稿保护照常运行。桌面端的聚焦和保存提示行为保持不变。

标签置顶和 Emoji 图标保存在笔记库的 `.memocard/tag-preferences.json`，同一本地笔记库的各浏览器及 App 共用。首次连接时会迁移已有浏览器设置；共享设置建立后以笔记库为准，避免旧缓存恢复已取消的置顶。打开页面、切回窗口或在可见页面约 5 秒内更新；并发修改按内容哈希校验并重试，保留其他客户端的修改。标签颜色、布局等其他偏好继续沿用各自的存储方式。

笔记属性支持拖动排序和「始终显示／为空时隐藏／始终隐藏」，常显字段不随属性开关收起，隐藏字段可通过隐藏属性入口临时显示。顺序与可见性保存在笔记库的 `.memocard/property-layout.json`，同库同键共用；修改布局不改正文或更新时间。名称、值、多行内容与拖动手柄的布局规则见 [笔记属性布局](docs/NOTE_PROPERTIES_LAYOUT.md)。

移动端侧栏导航宽度为屏幕的 85%、最大 360px，不显示右上角关闭按钮，可点击右侧磨砂遮罩、选择导航项或按 Esc 关闭。移动端标签操作从顶部标题下拉菜单进入，支持置顶、取消置顶和编辑名称／图标，编辑表单使用底部弹层；侧栏仅保留标签导航与展开，桌面端仍保留侧栏菜单。移动端笔记库、快速记录和标签编辑底部弹层提供顶部拖动横条，可从横条或标题区域向下拖动关闭，距离不足回弹，内容区域保持正常滚动；关闭按钮和磨砂遮罩关闭仍保留。快速记录下拉收起保留草稿，保存期间禁止拖动关闭；笔记库底部全宽弹层关闭后回到侧导航，桌面端保留悬浮菜单。Web 移动端导航、单个与组合操作及浮层关闭按钮复用 ActionGroup：外框高 40px、内部按钮 36px、内边距 2px；底部搜索与快速记录入口使用 48px 外框和 44px 内部按钮。容器统一使用单层 control 阴影，浅色沿用页面底色，深色 Web 移动端采用稍亮的卡片底色；内部按钮不叠加阴影或描边，键盘焦点单独显示；PC 与 APP 沿用原控件。弹层关闭图标为 16px；拖动横条上下留白各为 8px。顶部栏保留导航/返回、当前页标题和更多操作，详情页隐藏顶部重复标题、保留可编辑正文标题；顶部栏高度与两侧边距保持不变，移动端搜索通过底部左侧的独立圆形按钮进入。移动端搜索全屏显示并自动聚焦，查看笔记再返回时保留关键词、分页结果与滚动位置，退出搜索后恢复原页面位置；桌面端继续使用原有搜索弹窗。首页与笔记列表底部提供轻量输入栏，点击后展开快速记录，支持文字、标签和图片，复用同一份本机临时草稿；收起保留内容，保存失败可重试，成功后清空并收起。移动端首页、所有笔记、标签与快捷筛选页面通过顶部标题下拉菜单切换卡片／列表，当前视图显示勾选，标签操作以分隔线区分；正文不显示布局切换栏，沿用原有布局记忆，首页独立保存布局；首页正文仅保留最近更新／已固定分段切换。搜索与快速记录从底部进入。移动端首页的快速输入统一收进底部入口，底栏独立占位，不覆盖列表，其他输入框聚焦时收起。笔记详情、设置和回收站不显示底部输入栏，桌面端仍使用原有主页输入、导航与新建入口。

笔记详情菜单支持删除笔记，左下角笔记库菜单中的「回收站」可查看只读内容并恢复，也可在确认后永久删除。恢复会保留原文和附件；同名文件按新名称恢复，不覆盖现有内容。永久删除只移除对应的回收笔记，图片附件保留。回收目录内的 Markdown 与身份信息随笔记库保留。

## 开发

跨端 UI 的现行规则、token 维护、Storybook 与原生 Preview 入口见[设计维护入口](design/README.md)。

本次验证环境：Node 24.18.0、pnpm 10.34.1、Xcode 27.0；最低系统目标 macOS 14 / iOS 17；编译 iOS 原生玻璃界面需要 Xcode 26 或以上，CI 在 macOS 26 上显式使用 Xcode 26.6。

```sh
pnpm install --frozen-lockfile
pnpm verify
pnpm build:ios
pnpm build:service
```

`build:ios` 默认构建模拟器。真实设备与重新签名步骤见 [安装说明](docs/INSTALLATION.md)。菜单栏服务的安装和签名见 [本地跨浏览器服务](docs/LOCAL_SERVICE.md)。

`build:ios` 构建原生客户端。`build:service` 将 React 静态资源打包进菜单栏服务，运行时通过本机 HTTP 提供。`scripts/generate-project.py` 只使用 Python 标准库，不依赖 xcodegen；工程变更应编辑该脚本后重新生成。

CI 根据 PR 的累计差异选择设计、Web、原生测试和需要构建的平台。推送到 `main` 时，只有前一个提交已通过同一工作流才使用增量验证。共享配置、无法识别的路径或无法确认的基线触发全量验证。`release` 汇总所有适用检查。提交前运行 `pnpm verify:changed`，可按暂存路径选择检查并验证当前工作树；加 `--plan` 可预览命令。完整发布检查仍使用 `pnpm verify:release`。详见 [CI 验证与耗时](docs/CI_VERIFICATION.md)。

Simulator 首次 runtime 枚举包含 CoreSimulator 初始化，限时 180 秒；后续环境查询/工程读取 30 秒，创建设备 60 秒；既有 runtime cache / boot / install / spawn 与业务断言预算不变，不重试。每条命令记录阶段、命令、期限、耗时和退出状态，环境失败后执行有界诊断。CI 在探针内完成一次 Simulator 启动和就绪检查，不再预检后关闭重启；上传环境阶段日志、探针标准输出/错误、源文件 SHA256 与断言结果，保留 7 天（失败阶段尚未产生的文件可能缺失），不上传整个 App/DerivedData。

### 独立 Web

桌面 Chrome / Edge 可直接选择、创建、切换本机文件夹。Markdown 与图片写入所选目录；草稿和目录授权保存在当前浏览器的 IndexedDB。启动下方开发服务器即可使用，生产构建 `apps/ui/dist` 可部署到 HTTPS 静态托管。本次没有公开发布网站；其他电脑需要同步好自己的本地文件夹后单独授权。详见 [独立 Web](docs/BROWSER_VAULT.md)。

### 本地跨浏览器服务

Safari、Codex、Chrome 和 Edge 的推荐本机入口是独立菜单栏应用 `MemoCardService.app`。运行 `pnpm build:service && pnpm install:service` 安装后，用 `memocard serve` 请求服务打开经过鉴权的 loopback 页面。网页可通过系统目录选择器打开、创建或切换笔记库，正式 Markdown 和附件直接写回原文件夹；切库不更换端口，但会让旧标签页的会话失效。详细构建、安全边界与验收要求见 [本地跨浏览器服务](docs/LOCAL_SERVICE.md)。

### 本机 Web

推荐通过 `MemoCardService.app` 或 `memocard serve` 打开本机 Web。浏览器通过菜单栏服务连接笔记库，可以查看、新建、编辑、保存草稿和导入图片。已有笔记库的接入步骤见[安装说明](docs/INSTALLATION.md#mac-上的本机-web)。

网页资源随宿主打包。服务更新重启后，同一笔记库可在原端口恢复会话，页面会自动重连并保留编辑内容。端口被占用或旧会话已撤销时，需要从菜单栏重新打开本机 Web。一次性启动链接仅用于当前授权。详细边界与验证见 [本机 Web](docs/LOCAL_WEB.md)。

### 开发界面预览

在仓库根目录启动开发服务器，并保持终端运行：

```sh
pnpm --filter @memocard/ui dev
```

打开 <http://127.0.0.1:5180/>。不要直接用 `file://` 打开 `apps/ui/index.html`，源码入口需要 Vite 处理。此地址现在是独立 Web：受支持浏览器可以直接授权并读写本机文件夹。不支持目录访问的浏览器会显示兼容性说明。

唯一 Storybook 使用当前生产组件，启动 `pnpm --filter @memocard/ui storybook` 后访问 <http://127.0.0.1:6016/>；整页状态与流程入口使用 `pnpm --filter @memocard/ui dev:states`，地址为 <http://127.0.0.1:5182/>。Storybook 配置位于 `.storybook`，故事位于 `ui/stories`；旧组件与旧 Storybook 已退出维护。生产资源只输出 `apps/ui/dist`，状态预览和 Storybook 构建各自隔离。

### 语义富文本编辑

Web 和 H5 的笔记编辑器使用 Tiptap / ProseMirror，与安全 Markdown 阅读视图共用内容语义和排版。标题、强调、列表、引用、表格、公式和本地图片在同一编辑区呈现，保留撤销/重做、草稿与 Markdown 版本保护；不再使用光标逐行切换源码标记的旧编辑器。`⌘ / Ctrl + Enter` 保存，`⌘ / Ctrl` + 单击安全外链可用系统浏览器打开。未支持的扩展语法保留原格式，不能据此承诺任意 Markdown 扩展都能结构化编辑。实现与阅读配置见[内容风格](docs/CONTENT_STYLE.md)。

正常粘贴富文本或 Markdown 时，完整的行内代码标签（如 `#project/memocard`）会自动取消代码格式并识别为标签，其他排版和代码保持原样；纯文本粘贴和代码块内粘贴保持字面内容。已有笔记中的代码不会自动转换。

```text
apps/ui                 共享 React 界面；本机 Web / 浏览器目录适配
apps/apple              iOS 原生客户端、macOS 菜单栏服务与目录授权
packages/native-core    Swift/Yams 文件核心与本机草稿
packages/contracts      TypeScript 契约、协议说明与示例
apps/mcp                官方 MCP SDK stdio 适配器
tests/fixtures          仅合成数据
```

M1 扫描文件生成内存视图，没有伪装成已完成的 SQLite 索引。`coverage.complete` 仅描述本机可读覆盖，不代表 iCloud 已上传或其他设备已收到。

## 测试笔记库与 MCP

先在本机 Web 点击“创建笔记库”，选择专用空目录。真机验证时在 iCloud Drive 中新建专用测试目录，再由 iPhone 选择同一库；不要导入真实个人笔记。

在 MemoCardService 菜单的「MCP 笔记库权限」中为每个库分别选择「关闭」「只读」或「读写」。首次授权时导出到笔记库、Git 和 iCloud 之外的本机目录。切换 Web 笔记库不会改变 MCP 授权。搜索和标签统计默认覆盖全部已授权库。使用多个库时，下面的 smoke 命令需加 `--vault-id ID`。Codex 使用 `service-connection.json`，运行时由菜单栏服务保持连接。配置包含敏感令牌，不提交、不分享。

```sh
pnpm --filter @memocard/mcp build
pnpm --filter @memocard/mcp smoke --connection-file /绝对路径/service-connection.json
```

详细接口见 [MCP 接入](docs/mcp.md)。这里的 smoke 是 M1 本机平台验证，不代替计划要求的 M4 `pnpm memocard:read` Becoming 实际脚本验收。

## 数据与安全边界

原生与本机 Web 文件操作在 Swift 中协调执行；独立 Web 使用浏览器目录授权直接写文件，Node 不直接写笔记。菜单栏服务启用 App Sandbox，目录经系统选择器授权；MCP 连接配置为 `0600`，TCP 只绑定 `127.0.0.1`。本机 Web 使用独立 HTTP 服务和授权，不复用 MCP 令牌；MCP 仅开放读取、新建、带版本检查的修改、移入回收站与恢复，不开放永久删除。生产页面 CSP 仅允许本源连接及声明的本地资源；本机 Web 通过同源接口调用宿主，不向第三方数据端点请求。页面禁止 frame 和表单提交，Markdown 原始 HTML 不执行。

笔记文件是事实来源。当前版本对不完整扫描采取保守处理：保留本机草稿，拒绝正式覆盖保存。笔记库备份/恢复尚未实现，请勿将此验证版作为唯一笔记副本。

## 许可证

MemoCard 的原创代码和相关文档采用 [Mozilla Public License 2.0（MPL-2.0）](./LICENSE)。版权归 Divik Wu 所有（2026 年）。

> This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

除非另有说明，MemoCard 的品牌标识、应用图标和原创吉祥物图像不在上述授权范围内。

第三方代码、字体和图形素材沿用各自的许可证，详见[设计资源许可](./design/licenses/)、[Web 资源许可](./apps/ui/public/licenses/)和 [Apple 客户端字体许可](./apps/apple/Resources/NoteFonts/)。

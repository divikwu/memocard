# Web 正文图片加载失败与单张重试

基于 `aa0d4db91731aa9c3e697d437a5786818258c2ad` 及本地未提交的照片地图、信息展示改动。P0 和 P1 已实施。下方现场记录描述改动前的页面。

## 设计依据

- 范围为笔记详情页 `#/notes/:id` 的正文图片，包含本机 Web、独立 Web 和 H5。遵循[设计维护入口](../design/README.md)与[组件清单](../design/component-inventory.md)。没有针对此失败态的专门对齐规范或例外。
- [WebAppView](../apps/ui/ui/web/WebAppView.tsx#L167) → [Editor](../apps/ui/ui/business/Editor.tsx#L11) → [RichMarkdownEditor](../apps/ui/ui/business/RichMarkdownEditor.tsx#L22) → [正文图片节点](../apps/ui/src/rich-editor-core.tsx#L68) → [VaultImage](../apps/ui/ui/business/NoteMedia.tsx#L16)。[Markdown 阅读视图](../apps/ui/ui/business/NoteMarkdown.tsx#L9)复用同一组件。
- 当前服务提供的 NoteMedia 脚本、样式和 body-image 脚本均与本地构建一致。只读核对已打开页面，未刷新、重试或读取原始附件。故障注入使用独立测试数据。

## 改动前的核实结果

| 序号 | 问题 | 证据 | 建议 | 范围 | 置信度 |
| --- | --- | --- | --- | --- | --- |
| 1 | 失败说明与重试分离，点说明仍会打开失败的大图 | [NoteMedia.tsx 第 23–31 行](../apps/ui/ui/business/NoteMedia.tsx#L23)把说明放入查看大图按钮，重试为另一个同级按钮。[正文样式](../apps/ui/ui/business/note-content.css#L67)让前者独占整行。现场两者水平中心相距 325 px。测试页点提示出现“图片暂时无法读取，请关闭后重试。” | 提示和重试放入同一非交互容器，失败时取消大图入口 | 交互式正文图片 | 高 |
| 2 | 不同失败原因显示相同文案，路径提示可能误导 | [note-image.ts](../apps/ui/src/note-image.ts#L98)依据是否需要解析选择提示，捕获异常时未保留原因。[use-note-image.ts](../apps/ui/src/use-note-image.ts#L19)仅记录成功或失败。测试中扫描未完成、未授权及链接未命中均得到同样的路径提示 | 保留阶段和错误码，用可证实的原因选择文案 | 两种读取路径 | 高 |

## 读取故障的证据边界

- 现场共 8 张，按正文顺序第 4、6、7、8 张失败，选区内为最后 3 张。四项均没有 `src`、`srcset`、预留比例或等待下载标记。提示块为 704 × 44 px，重试按钮为 54 × 32 px。
- 优先查[链接解析](../apps/ui/src/vault-links.ts#L19)及[尺寸请求](../apps/ui/src/body-image.ts#L140)。留存的 404 对应静态资源路径，不能指认四张附件。不能从通用提示判定文件缺失、重名或 iCloud 状态。
- 在 Chromium 桌面和 WebKit 窄屏模拟。解析失败、尺寸请求 401 或 404、尺寸为空都能复现相同表象。尺寸请求 409 有专门的 iCloud 提示。拿到尺寸后再让预览失败，测试图片保留了宽高比。单张重试成功后其他项不变。
- [原生解析器](../packages/native-core/Sources/MemoCardCore/VaultStore.swift#L3049)可区分未找到、歧义和扫描未完成，[本机桥接](../apps/apple/Service/ServiceHost.swift#L681)可传递这些错误码。[资源接口](../packages/local-service/Sources/MemoCardLocalWeb/LocalWebServer.swift#L420)会把多类读取异常统一转成 404。若需确定每张原图的具体原因，应在获准后仅观察失败项重试时对应的桥接结果和尺寸响应。

## 实施与验证

- 正文图片的[失败布局](../apps/ui/ui/business/note-image-failure.css)与[错误分类](../apps/ui/src/image-failure.ts)随正文图片模块按需加载。已知尺寸保留原比例，未知尺寸排除 WebKit 对损坏图片替代文字的估高。图片操作菜单保留原位置，窄列留出菜单空间。
- [笔记库状态刷新](../apps/ui/src/App.tsx)确认已连接、索引结束且扫描完整时，只有扫描中、连接中断或授权失效的失败项会自动补试一次。未找到、同名和下载未完成等情况保留手动重试。浏览器只报告加载失败或本机资源接口返回 404 时使用通用说明。
- 使用独立测试笔记核对 8 张中 4 张失败、末尾连续 3 张失败、单张重试与自动恢复。另用浏览器临时文件夹补回一个缺失附件，确认相邻图片地址与 Markdown 原文不变。没有重写个人笔记、重绑附件或推断现场四张图的具体原因。

### 第一阶段　统一失败占位和操作

1. 在 [VaultImage](../apps/ui/ui/business/NoteMedia.tsx#L22) 将失败反馈移出查看大图按钮。保持图片引用、尺寸和重试绑定。加载中保留占位，失败时隐藏不可用画面、大图入口和实况角标。只有重试按钮可操作。重试中防止重复触发，成功后恢复正常图片交互。非交互预览只提示。
2. 在 [note-content.css](../apps/ui/ui/business/note-content.css#L67) 将正文失败项做成低对比度圆角占位。用 `--color-background-muted`、`--note-block-radius`、`--color-text-secondary`、`--font-size-sm`。沿用三倍 `--spacing-1` 内边距。提示与按钮同排成组居中，间隔两倍 `--spacing-1`，窄列和长文案允许换行并保持居中。参考 [NoteCardPreview](../apps/ui/ui/business/NoteCardPreview.tsx#L62) 的反馈组合，复用 [Button](../apps/ui/ui/components/button.tsx#L13) 的 `outline` 和 `sm`。无需新建通用控件。
3. 每张图保留原位置，连续失败不合并，不追加整屏空白。已知尺寸时在原预留区域内展示反馈。核对[图片工具和列布局](../apps/ui/ui/business/rich-editor.css#L133)不会遮挡按钮。重试不触发拖动、编辑、保存或打开大图。

### 第二阶段　区分原因，针对性恢复

1. 在 [note-image.ts](../apps/ui/src/note-image.ts#L104)、[body-image.ts](../apps/ui/src/body-image.ts#L85)、[use-note-image.ts](../apps/ui/src/use-note-image.ts#L19) 传递本次失败阶段与已有错误码。区分解析、尺寸读取、预览与解码。按来源、库绑定和重试次数隔离结果。重试、成功、切图清除旧提示与下载标记。不记录路径、坐标、图片或笔记内容。
2. 仅在有明确证据时显示具体说明。未找到用“未找到对应图片，请检查链接”，同名用“有多张同名图片，请使用完整路径”，扫描未完成用“笔记库仍在读取”，等待下载沿用 iCloud 提示。授权失效复用已有重连入口。未知错误用“图片暂时无法显示”并提供单张重试。
3. 只对有明确恢复信号的暂时性失败自动补试一次。手动重试仅重新绑定当前图片。高清升级失败保留可用预览。确认故障环节后补针对性的读取修复和回归用例，不猜测路径或自动重绑附件。

## 验收与边界

- 测试 8 张中 4 张失败、连续 3 张失败、无图片、初次加载、已知尺寸、再次失败、恢复成功及过期响应。检查桌面、375 px、320 px、多列、图注、两种主题和明暗模式。不得横向溢出。点提示不进入大图，恢复一张不刷新其他项。
- 更新 [NoteImage.test.tsx](../apps/ui/ui/business/NoteImage.test.tsx)、[note-image.lazy.test.ts](../apps/ui/src/note-image.lazy.test.ts)、[缺失附件 Story](../apps/ui/ui/stories/business-note-preview.stories.tsx#L162) 与 [浏览器回归](../scripts/test-default-ui.mjs)。将原来要求错误文案位于大图按钮内的断言改为验证独立反馈和重试。执行 `pnpm verify:web` 并确认全部通过。若涉及本机接口，再执行 `pnpm test:local-web` 和 `pnpm test:service-host`。实施通过后按[本机服务说明](../docs/LOCAL_WEB.md)构建、更新并验证实际页面。
- 仅验证其他消费者不受影响。列表封面、快速记录、属性图片、照片地图、信息面板、原生 iOS 均排除在此次改动外。若需更改用户附件、扩大授权或绕开唯一匹配检查，停止该分支并另行确认。无需新增全局设计规范。

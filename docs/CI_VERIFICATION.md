# CI 验证与耗时

完整验证按依赖拆分；`release` 仍是最终门禁，任一适用任务失败、取消或意外跳过都不能通过。

```text
changes ─┬─ release-web (Ubuntu) ── build-service (macOS)
         ├─ release-native (macOS: Swift / 协议 / 服务 / iOS 构建)
         └─ native-surfaces (独立 macOS: Simulator)
changes ─── design (Ubuntu: Storybook / UI)
         └─ release 等待上述所有适用任务
```

- `verify:web`：清单、token、UI primitive、CI/构建脚本回归、Web/MCP 类型/lint/单测/构建与 bundle 预算；依赖审计在 Web CI job 执行。
- `verify:native`：Swift 核心、真实 TCP 和 HTTP 契约；原生 CI job 另执行服务测试；纯 Swift 侧栏索引由 Ubuntu 使用 swiftc 编译并测试；工程漂移在 Ubuntu 的 changes 任务检查，真实 Simulator 探针在独立 macOS runner 执行，避免运行中的模拟器与 TCP/HTTP 边界测试争用同一机器资源。
- `pnpm verify` 组合 Web 与原生核心；`pnpm verify:release` 本地始终保留完整检查与 iOS、菜单栏服务构建。
- 需要构建 iOS 时，release-native 在同一台 Mac 上完成原生测试和 iOS 构建。Service 在 Web 产物就绪后申请 runner，校验提交、资源哈希和签名。完整流程共申请三台 Mac。
- Web job 成功后发布当前 run 和提交 SHA 专属产物，包含完整文件列表及 SHA256。服务构建在恢复资源前验证 checkout、提交和全部文件；缺失、增加、损坏、符号链接或错提交均失败，不能回退到未经验证的本机旧 bundle。
- 产物名称不包含 run attempt，以支持仅重跑失败的原生任务；重跑全部任务会覆盖同一 run 的产物。Web 产物保留 1 天，过期后需要重新运行 Web job，不能跳过校验。
- 独立探针 job 在工程漂移检查后立即运行探针，不安装 Node 依赖或执行其他单测，尽早暴露冷启动失败。不再单独启动、关闭预检设备；探针内部在编译前检查 runtime 并启动一次，持续使用同一设备至安装和断言结束。独立 `--prepare-only` 仍保留本地清理；命令期限、失败诊断、60 秒断言预算和探针卸载/自建设备清理不变。
- `changes` 始终执行 CI 路由、Web 产物和环境控制脚本单测。设计任务与 Web 验证同时启用时，UI 单测在 Web 任务中执行一次。仅改 Storybook 时，由设计任务执行 UI 单测。修改浏览器和预览夹具实现时，同时运行设计交互检查与 UI 包单测。

## Apple 检查复用与排队基线

PR 仍在 macOS 上执行计划中的 Simulator、iOS 构建、Apple 网络框架测试和服务签名检查。合并后，Ubuntu 通过 GitHub API 核对前一版主干已通过、同库 PR 已 squash 合入当前提交、PR 门禁记录的 Git tree 与主干一致、测试合并提交的两个父提交分别是前一版主干和 PR head。逐项复用成功的 Apple job，并在主干运行摘要中链接原始验证。Linux 检查照常运行。直接推送、基线变化、证据缺失或 API 查询失败时，仍运行对应的 Apple 检查。此流程复用测试结果，发布用的二进制仍须按发布流程构建签名。

PR #143 的三个代码版本共有 7 个未取得 runner 的 macOS job，每个从创建到取消为 15 分 02 秒，合计 105 分 14 秒任务等待，其中部分并行。最后一个版本出现三次容量取消（模拟器一次、服务构建两次），从首个 job 创建到最终通过共 43 分 18 秒。随后主干另耗时 17 分 27 秒。这些数据包含实际排队和执行，不代表每次合并的固定收益。[首个版本](https://github.com/divikwu/memocard/actions/runs/48592322036) · [第二个版本](https://github.com/divikwu/memocard/actions/runs/48602661480) · [最终版本](https://github.com/divikwu/memocard/actions/runs/48607552667) · [主干](https://github.com/divikwu/memocard/actions/runs/48616371763)

## 按改动选择任务

PR 使用从合并基点到当前分支的累计差异。推送到 `main` 时，先查询同一仓库、同一工作流在前一 SHA 上成功完成的 `main` push。仅当基线匹配且为当前提交的祖先时，才检查这两个提交的差异。前一次检查取消、失败、仍在运行，或查询失败时，本次执行全量检查。

| 改动 | 验证任务 | 原生构建 |
| --- | --- | --- |
| 允许列表中的文档、图片 | 文档和设计清单检查及对应单测 | 无 |
| 仅修改已登记的浏览器测试文件（排版、主题、UI 质量） | Storybook 类型检查、对应文件 lint，并逐文件执行已有浏览器矩阵（CI 含 Firefox，UI 质量含触屏）；CI 执行生产依赖审计 | 无 |
| `design/token-coverage.generated.md` | 设计清单及对应单测、token 生成结果一致性 | 无 |
| Storybook 配置（含 `vite.storybook.config.ts`）或故事 | 设计与 UI，含浏览器交互 | 无 |
| Web 生产代码（`apps/ui/src`、`apps/ui/ui/business`、`apps/ui/ui/web` 的 TS、TSX、CSS） | 设计与 Web | 服务 |
| 上述目录的 `.test.ts`、`.test.tsx` | UI 包类型、lint 和单测 | 无 |
| `apps/ui/test-support`、`apps/ui/ui-state-fixtures` 及 Storybook 用的 `web/workspace-fixture.ts` | 夹具实现跑设计与 Storybook 交互、预览构建和 UI 包单测；仅改夹具单测时跑 UI 包类型、lint 和单测 | 无 |
| `scripts/test-default-ui.mjs` | 当次生产 Web 构建、包体检查和 Chromium / WebKit 冒烟测试 | 无 |
| macOS 服务、隧道、`local-service/Sources` | 原生核心、网络、服务及侧栏测试 | 服务 |
| `native-core/Sources` 的 Swift 源码 | 原生测试和 iOS 模拟器 | iOS、服务 |
| 仅修改已登记的模拟器控制器 Python 单测 | Ubuntu 的 changes 任务运行控制器测试 | 无 |
| 仅修改原生界面探针的 Swift 入口或 Python 控制器 | Ubuntu 验证路由、控制器与工程漂移，macOS 运行真实模拟器探针 | 无单独打包任务 |
| 两个 Swift 包的 XCTest，或已登记的服务测试及其宿主夹具 | 原生测试 | 无 |
| 共享配置、生成的 token、工作流、其他路径、无法解析的差异 | 全量 | 全部 |

仅修改已登记浏览器测试的内容时才按文件筛选。新增、删除、重命名测试，或同时修改其他文件时，按常规范围验证。混合改动取所需任务和平台的并集。重命名同时检查旧路径和新路径。具体允许列表见 [ci-scope.mjs](../scripts/ci-scope.mjs)。菜单栏服务需要构建时，Web 任务构建该提交的 UI 并检查包体预算，服务打包使用经过哈希校验的 Web 产物。`release` 核对每项任务的成功或跳过状态，缺失、取消或意外跳过都会失败。

## 提交前在本地验证

`pnpm verify:changed --plan` 打印暂存改动对应的命令，`pnpm verify:changed` 顺序执行，遇到失败即停止。选择范围使用 Git 暂存区，包括删除和重命名前后的路径。命令读取当前工作树，因此同一文件里未暂存的编辑也会影响测试结果。没有暂存改动时直接退出。

本地与 CI 共用路径分类和 Web、设计命令。服务打包复用本次构建的 Web 资源。GitHub 继续负责按提交校验跨 runner 的产物以及汇总门禁。单独使用 `pnpm verify`、`pnpm verify:native` 或 `pnpm verify:release` 仍执行原有范围的检查。

## 改造前基线

来源：[main eeb60ec 的实际 CI](https://github.com/divikwu/memocard/actions/runs/39402690640)，不是估算。

| 阶段 | 耗时 |
| --- | --- |
| release-native 总计 | 20m23s |
| 独立 Simulator 预检 | 2m51s |
| 混合 Web/原生核心 verify | 4m33s |
| Simulator 探针步骤 | 4m35s |
| 当时的桌面客户端构建（已退役） | 1m53s |
| iOS 构建 | 1m50s |
| Service 构建 | 2m37s |

该次预检 boot 102.787s、随后 shutdown 57.872s；探针再次 boot 34.417s。探针构建 53.225s，App 内断言 19.304s；安装、启动和卸载另计。这些数据不能推断 App FPS 或真机性能。

改造后比较整个 run 的墙钟耗时、各 job 执行/排队时间、Simulator 阶段以及全部 runner 分钟；并行缩短关键路径但增加机器数量，冷启动或配额排队可能抵消收益。一次运行仅是样本，不承诺固定加速比例。验收必须包含完整 CI、当前原生构建、签名和门禁回归，不以局部单测替代。

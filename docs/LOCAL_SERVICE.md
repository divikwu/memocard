# 本地跨浏览器服务

`MemoCardService.app` 是独立的 macOS 菜单栏宿主。它以 Safari、Codex、Chrome 和 Edge 为兼容目标，通过随机 loopback 地址读写用户授权的 Markdown 笔记库；正式内容与附件仍直接保存在原文件夹。每个浏览器必须完成真实验收后才能标记为已支持。

## 构建与安装

```sh
pnpm build:service
pnpm install:service
~/.local/bin/memocard serve
```

本地安装位置为 `~/Applications/MemoCardService.app` 和 `~/.local/bin/memocard`。当前交付不包含 notarization、Homebrew、自动更新或公开下载。

CLI 仅把 `memocard-service://open-web` 交给指定 App。它不读取 App 容器、笔记库或控制 socket；停止服务、切换笔记库和退出只能从菜单栏完成。

在菜单栏启用“登录时启动”后，服务会在登录 macOS 时后台运行，恢复上次的笔记库并自动启动本机 Web，不会自动打开浏览器。手动启动 App 也采用相同行为；需要访问页面时点击“打开 Web”或运行 `memocard serve`。点击“停止 Web”可停止监听，之后“打开 Web”会重新启动监听。

### 已配置的 ChatGPT 私有隧道

安装脚本会在 `~/.config/memocard/.env.tunnel`、`tunnel-profiles/memocard.yaml` 和 `~/.local/bin/tunnel-client` 均已存在时，安装应用内的隧道辅助程序。它沿用 MemoCard 登录项：服务启动时连接隧道，服务退出时停止隧道，隧道异常退出后自动重试。关闭 MemoCard 的登录启动后，下次登录不会单独连接隧道。辅助程序由用户级 launchd 管理，并关联 `dev.divikwu.memocard.service`；无需管理员权限。

API Key 仍仅保存在原 `.env.tunnel` 文件中，运行时传给隧道子进程，不写入应用包、启动项或日志。笔记服务保持原有 App Sandbox；辅助程序在沙盒外运行，以执行已配置的隧道及 MCP 命令。电脑需保持开机、联网，且 MemoCard 服务正在运行。安装程序不创建 Key、隧道或 ChatGPT 插件。

系统设置将辅助进程归到 MemoCard 名下需要有效的开发者签名。构建可使用 `MEMOCARD_TEAM_ID`；本机也可把 Team ID 保存为 `~/.config/memocard/service-signing-team`，让后续构建沿用同一签名。环境变量优先。无开发者签名的构建仍可运行，但系统可能将辅助进程单独显示。

安装更新前会先停止旧辅助进程。隧道与辅助进程属于同一 launchd 进程组，辅助进程崩溃时系统也会清理旧隧道，避免恢复后产生重复连接。启动项注册失败时恢复原配置。可用 `pnpm test:tunnel` 运行隔离的进程生命周期和安装迁移回归测试；测试不会访问真实笔记或 API Key。

## 笔记库与会话

- 服务可以在未选择笔记库时打开 Web，页面显示未连接状态并提供打开或创建入口。
- Web 在侧栏或菜单栏中切换当前库。MCP 可同时访问多个库，切换 Web 不会改变其授权或连接。
- 通过「MCP 笔记库权限」逐库选择「关闭」「只读」或「读写」。新增库默认关闭，升级只继承原连接库已有的权限。所有客户端共用一份配置，详见 [MCP 接入](mcp.md)。
- 笔记库目录应彼此独立。检测到嵌套笔记库时，MCP 会暂停外层库的读写，防止通过外层库访问内层内容。内层库仍按自身权限访问，Web 继续按原规则读取子目录。
- 目录选择由服务中的 `NSOpenPanel` 完成。授权通过 security-scoped bookmark 保存在服务自己的沙盒容器。
- 取消或无效候选不会替换当前笔记库。
- 成功切库时 HTTP 端口保持不变，旧 session 与未使用 token 全部失效；发起切换的标签页通过新的 `reconnectUrl` 换取会话。
- 本机 Web 的草稿和目录授权由菜单栏服务保存，Chrome / Edge 直连模式使用浏览器自己的存储。两个入口可通过同一个 Markdown 笔记库访问已保存的笔记和附件。

## 安全边界

服务只监听 `127.0.0.1`，使用随机端口、精确 Host/Origin、一次性两分钟 fragment token、HttpOnly SameSite=Strict cookie、严格 CSP 和接口 allowlist。服务不记录 token、bookmark、正文或图片内容。

## 验证

```sh
pnpm test:service
pnpm build:service
codesign --verify --deep --strict build/local-service/MemoCardService.app
```

自动化不能替代真实目录选择。发布支持声明前，还需要在 Safari、Codex、Chrome 和 Edge 中分别完成建库、切库、编辑、图片、重启恢复和原文件写回验证。

### 2026-09-29 本机验收状态

| 浏览器 | 已验证 | 尚未验证 |
| --- | --- | --- |
| Chrome | 已安装服务兑换会话；读取同一 Vault；新建笔记直接写回原 Markdown | 本轮未重复图片导入与服务重启恢复 |
| Safari | 已安装服务兑换会话；读取同一 Vault；刷新后读到 Chrome 写回内容 | 本轮未执行 Safari 内编辑、图片导入与服务重启恢复 |
| Codex | 已安装服务兑换会话；读取同一 Vault；自动看到 Chrome 写回内容 | 本轮未执行 Codex 内编辑、图片导入与服务重启恢复 |
| Edge | 自动化契约和相同 HTTP 页面已覆盖 | 本机未安装 Edge，因此仍不能标记真实浏览器验收通过 |

三端验收使用同一服务进程、同一随机端口和合成测试库；一次性 token 兑换后均回到不含 token 的普通页面地址。Chrome 保存后，磁盘中的原文件及另外两端均显示第 9 篇笔记。该记录只证明表中列出的路径，不替代完整发布验收清单。

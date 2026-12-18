# 第一阶段：SSH 核心能力增强 — 实施计划与交付记录

基线 `main` @ `0c805ec`；分支 `feat/phase1-ssh-core`。每一项一个独立提交，附单元测试，CI（swift-tests + build-simulator）验证。

## 0. 主线基线与上游同步（前置收口）

| 项 | 交付 | 状态 |
|---|---|---|
| 主线仓库对齐 | 本地 `origin` → `wedfkewn/tamio-app`，`upstream` → `zxfccmm4/tamio`，`main` 对齐 `0c805ec` | ✅ |
| 上游变更检测工作流 | `.github/workflows/upstream-sync-check.yml`：定时 / 手动比较 `upstream/main` 与 `main`，有新增提交时开 issue 并附冲突预判；**不自动覆盖 `main`** | ✅ |
| 上游同步说明 | `docs/upstream-sync.md` | ✅ |
| 自定义功能清单 | `docs/custom-features.md` | ✅ |

## 1. 连接管理

| 工作包 | 实现 | 文件 | 测试 |
|---|---|---|---|
| WP1.1 指数退避重连 | 新增 `ReconnectPolicy`（指数 × 倍数，封顶，±jitter，可配次数）；`TerminalContext` 与 `PortForwardContext` 改用它 | `Connection/ReconnectPolicy.swift`、`Terminal/TerminalContext.swift`、`PortForward/PortForwardContext.swift` | `ReconnectPolicyTests`、`TerminalReconnectTests`（更新） |
| WP1.2 双端网络切换检测 | `NetworkPathWatcher`（`NWPathMonitor` + 0.4s 防抖）从 iOS App 提升为 `TamioModule` 共享类型；macOS 接入：路径恢复后自动重连已断开会话 | `Connection/NetworkPathWatcher.swift`、`Application/Tamio/.../TerminalManager.swift`、`TamioApp.swift`、`TamioMobile/.../MobileTerminalLifecycle.swift` | 复用既有 iOS 行为 + 代码级接入 |
| WP1.3 连接延迟检测 | `TCPLatencyProbe`（非阻塞 connect + poll 计时）；`ConnectionLatencyStore` 记录每台服务器最近一次 TCP 与 SSH 握手耗时（含滑动历史） | `Connection/TCPLatencyProbe.swift`、`Connection/ConnectionLatencyStore.swift` | `ConnectionLatencyTests` |
| WP1.4 异常分类与诊断 | `SSHErrorClassifier` 把 libssh2 / NSRemoteShell 的错误文本归到 DNS / 超时 / 拒绝 / 不可达 / Host Key / 认证 / 代理 / 握手 / 配置 / 断开 / 未知，并给出排查建议 | `Diagnostics/SSHErrorClassifier.swift` | `SSHErrorClassifierTests` |
| 复用（不改） | KeepAlive（`NSRemoteShell`：`libssh2_keepalive_config` + `SO_KEEPALIVE`）、Host Key 校验（`KnownHosts`）、连接历史（`RecentConnection`）、多连接并发（`SSHConnectionPool`） | — | 既有测试 |

## 2. Tmux 管理（新模块）

| 工作包 | 实现 | 文件 | 测试 |
|---|---|---|---|
| WP2.1 解析与命令 | `TmuxPane` / `TmuxWindow` / `TmuxSession` 模型；`tmux list-sessions/-windows/-panes -F …` 输出解析；命令构造（参数一律单引号转义）；`has-session` 探测 | `Tmux/TmuxModels.swift`、`Tmux/TmuxParser.swift`、`Tmux/TmuxCommands.swift` | `TmuxTests` |
| WP2.2 控制器 | `TmuxController`：检测是否安装 tmux（不强制安装）、列出/新建/重命名/关闭会话、窗口与窗格、`attach`/`switch-client` 命令生成、持久化会话模式（`new-session -A -s`） | `Tmux/TmuxController.swift` | `TmuxTests` |

## 3. 终端增强

| 工作包 | 实现 | 文件 | 测试 |
|---|---|---|---|
| WP3.1 片段参数模板 | `SnippetTemplate`：解析 `{{name}}` / `{{name:default}}` 占位符，渲染时按 POSIX shell 规则转义 | `Snippet/SnippetTemplate.swift` | `SnippetTemplateTests` |
| WP3.2 片段收藏（置顶） | `RDSnippet.isPinned`（向后兼容解码，缺省 false），列表排序把置顶放前 | `Snippet/RDSnippet.swift` | `SnippetTemplateTests` |
| WP3.3 命令历史 | `CommandHistoryStore`：每台服务器的历史命令环形存储、去重、检索、持久化（JSON），支持收藏 | `Terminal/CommandHistoryStore.swift` | `CommandHistoryStoreTests` |
| WP3.4 分屏终端 | 评估结论：Ghostty 的 splits 快捷键在 `ConfigKeybindingEditor` 中被隐藏；完整分屏需改渲染层，本阶段先完成评估文档，不改变现有终端渲染 | 见 `phase-1-plan` 附录 | — |
| WP3.5 外接键盘 | iOS `UIKeyCommand` 快捷键发现 HUD 见后续提交 | — | — |

## 4. SSH 隧道扩展

| 工作包 | 实现 | 文件 | 测试 |
|---|---|---|---|
| WP4.1 端口冲突检测 | `PortForwardValidator`：本地绑定端口占用探测（POSIX bind 探测）+ 同机同端口规则冲突；`PortForwardBackend` 启动前校验 | `PortForward/PortForwardValidator.swift` | `PortForwardValidatorTests` |
| WP4.2 流量统计 | `PortForwardTraffic` 计数（连接次数、上下行字节、速率），嵌入 `PortForwardContext` | `PortForward/PortForwardTraffic.swift` | `PortForwardTrafficTests` |
| WP4.3 跳板链路 | `RDMachine.resolvedJumpChain` 已有：补 `JumpChainFormatter` 生成 `本机 → 跳板1 → 跳板2 → 目标` 展示，并检查环路 | `Machine/JumpChainFormatter.swift` | `JumpChainFormatterTests` |

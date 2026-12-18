# 第一阶段：SSH 核心能力增强 — 实施计划与交付记录

基线 `main` @ `0c805ec`；分支 `feat/phase1-ssh-core`。每一项一个独立提交，附单元测试，CI（swift-tests + build-simulator + build-macos）验证。

图例：✅ 已交付并有单测；🟡 仅完成模型 / 命令层或只做了评估，界面接入待后续；❌ 本阶段未做。

## 0. 主线基线与上游同步（前置收口）

| 项 | 交付 | 状态 |
|---|---|---|
| 主线仓库对齐 | 本地 `origin` → `wedfkewn/tamio-app`，`upstream` → `zxfccmm4/tamio`，`main` 对齐 `0c805ec` | ✅ |
| 上游变更检测工作流 | `.github/workflows/upstream-sync-check.yml`：定时 / 手动比较 `upstream/main` 与 `main`，有新增提交时开 issue 并附冲突预判；**不自动覆盖 `main`** | ✅（工作流只在 `workflow_dispatch` / 定时触发，功能分支推送不会触发它，尚未在 Actions 上实跑） |
| 上游同步说明 | `docs/upstream-sync.md` | ✅ |
| 自定义功能清单 | `docs/custom-features.md` | ✅ |

## 1. 连接管理

| 工作包 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| WP1.1 指数退避重连 | 新增 `ReconnectPolicy`（指数 × 倍数，封顶，±jitter，可配次数）；`TerminalContext` 与 `PortForwardContext` 改用它；端口转发在一次连接稳定 30 s 后重置重试计数 | `Connection/ReconnectPolicy.swift`、`Terminal/TerminalContext.swift`、`PortForward/PortForwardContext.swift` | `ReconnectPolicyTests`、`TerminalReconnectTests`（更新） | ✅ |
| WP1.2 双端网络切换检测 | `NetworkPathWatcher`（`NWPathMonitor` + 0.4s 防抖）从 iOS App 提升为 `TamioModule` 共享类型；macOS 接入：`TerminalManager.startNetworkRecovery()` 在路径恢复后重连已断开（用户未主动关闭）的会话 | `Connection/NetworkPathWatcher.swift`、`Application/Tamio/.../TerminalManager.swift`、`TamioApp.swift`、`TamioMobile/.../MobileTerminalLifecycle.swift` | 复用既有 iOS 行为 + macOS 代码级接入（网络切换本身无法在单测模拟） | ✅（macOS 侧无单测） |
| WP1.3 连接延迟检测 | `TCPLatencyProbe`（非阻塞 connect + poll 计时，仅 Darwin）；`ConnectionLatencyStore` 记录每台服务器最近一次 TCP 与 SSH 握手耗时（每台保留 20 条）；`TerminalContext` 在会话就绪时记录 SSH 握手耗时 | `Connection/TCPLatencyProbe.swift`、`Connection/ConnectionLatencyStore.swift` | `ConnectionLatencyTests` | ✅ |
| WP1.3 展示 | macOS 服务器检查器概览显示最近一次登录耗时（`· N ms`） | `Foundation/MachineStatusView/.../ServerInspector.swift` | — | 🟡（仅 macOS 检查器；iOS 无入口） |
| WP1.4 异常分类与诊断 | `SSHErrorClassifier` 把 libssh2 / NSRemoteShell 的错误文本归到 DNS / 超时 / 拒绝 / 不可达 / Host Key / 认证 / 代理 / 握手 / 配置 / 断开 / 未知，并给出排查建议 | `Diagnostics/SSHErrorClassifier.swift` | `SSHErrorClassifierTests` | ✅（纯分类函数；尚未接到连接失败提示界面） |
| 复用（不改） | KeepAlive（`NSRemoteShell`：`libssh2_keepalive_config` + `SO_KEEPALIVE`）、Host Key 校验（`KnownHosts`）、连接历史（`RecentConnection`）、多连接并发（`SSHConnectionPool`） | — | 既有测试 | ✅ |

## 2. Tmux 管理（新模块）

| 工作包 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| WP2.1 解析与命令 | `TmuxPane` / `TmuxWindow` / `TmuxSession` 模型；`tmux list-sessions/-windows/-panes -F …` 输出解析（字段数严格匹配，含 tab 的字段整行拒绝而不是错拼）；命令构造（参数一律单引号转义，`=name` 精确匹配）；`has-session` 探测 | `Tmux/TmuxModels.swift`、`Tmux/TmuxParser.swift`、`Tmux/TmuxCommands.swift`、`Utils/ShellQuote.swift` | `TmuxTests` | ✅ |
| WP2.2 控制器 | `TmuxController`：检测是否安装 tmux（不强制安装；`availability()` 返回 `TmuxAvailability?`，未连接 / 未认证或输出无法识别时为 nil「未知」，不冒充「未安装」）、列出 / 新建 / 重命名 / 关闭会话、窗口与窗格、`attach` / `switch-client` 命令生成、持久化会话模式（`new-session -A -s`）、断线后 `attach -t` 恢复 | `Tmux/TmuxController.swift` | `TmuxTests` | ✅（仅模块层） |
| WP2.3 界面与接线 | SwiftUI 会话浏览器（会话 / 窗口 / 窗格列表）、普通 SSH 与持久化会话两种连接模式的入口 | — | — | ❌（未接到 `MonitorSession` / 终端界面；目前只能由代码调用控制器） |

## 3. 终端增强

| 工作包 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| WP3.1 片段参数模板 | `SnippetTemplate`：解析 `{{name}}` / `{{name:default}}` 占位符，渲染时按 POSIX shell 规则转义；`RDSnippet.parameters` / `rendered(with:)` | `Snippet/SnippetTemplate.swift`、`Snippet/RDSnippet.swift` | `SnippetTemplateTests` | 🟡（模型与渲染完成；填表交互界面未做） |
| WP3.2 片段收藏（置顶） | `RDSnippet.isPinned`（向后兼容解码，缺省 false），macOS `SnippetsView` 与 iOS `SnippetView` 置顶排序 + 右键 置顶/取消置顶 | `Snippet/RDSnippet.swift`、`Application/Tamio/.../SnippetsView.swift`、`TamioMobile/.../SnippetView.swift` | `SnippetTemplateTests`、`GroupPersistenceTests`（更新） | ✅ |
| WP3.3 命令历史 | `CommandHistoryStore`：每台服务器上限 200 条、去重、检索、收藏项永不裁剪；`shared` **仅内存**（`file: nil`，不写盘），传文件 URL 才持久化（后续由历史面板提供受控开关）；`SecretPromptGate` 在输出以密码 / 口令类提示结尾时丢弃输入（sudo 密码、密钥口令不会被记成命令）；`TerminalInputLineTracker` 从终端输入重建命令行（处理 Return / Backspace / Ctrl-C / Ctrl-U / Ctrl-W / CSI 方向键）；`TerminalContext.insertBuffer` 对 `.machine` 会话喂给它 | `Terminal/CommandHistoryStore.swift`、`Terminal/SecretPromptGate.swift`、`Terminal/TerminalInputLineTracker.swift`、`Terminal/TerminalContext.swift` | `CommandHistoryTests` | 🟡（采集与存储完成；历史检索面板界面未做） |
| WP3.4 分屏终端 | 评估结论：Ghostty 的 splits 快捷键在 `ConfigKeybindingEditor` 中被隐藏；完整分屏需改渲染层（`TamioTerminal` 表面管理），本阶段只做评估 | — | — | ❌（评估结论见下） |
| WP3.5 外接键盘 | iOS `UIKeyCommand` 快捷键发现 HUD 与硬件键盘组合 | — | — | ❌ |

### WP3.4 分屏评估结论

- 当前终端层（`TamioTerminal` / Ghostty surface）一个标签页对应一个 surface，没有多 surface 容器；iPadOS 与 macOS 的系统级分屏（Stage Manager / 窗口并排）已可用。
- 应用内分屏需要：surface 容器（N 个 surface 的布局树）、焦点路由、每个 surface 独立的生命周期与主线程释放（见 `MainActorBox`），以及 `ConfigKeybindingEditor` 放开 splits 快捷键。改动面在渲染与输入路由核心，风险高，建议作为独立阶段立项，不在第一阶段内匆忙实现。
- 未做任何改动，不影响现有终端渲染。

## 4. SSH 隧道扩展

| 工作包 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| WP4.1 端口冲突检测 | `PortForwardValidator`：本地端口绑定探测（POSIX bind 探测）+ 同机同端口规则冲突 + 运行中隧道的本地端口冲突；`PortForwardBackend.createSession` 启动前校验并回报冲突原因 | `PortForward/PortForwardValidator.swift`、`PortForward/PortForwardBackend.swift` | `PortForwardValidatorTests` | ✅ |
| WP4.2 流量统计 | 字节计数与实时速率 | — | — | ❌（未实现：端口转发的数据通路在 Objective-C 的 `External/NSRemoteShell`（`NSLocalForward.m` / `NSDynamicForward.m`）里，需要在包一层计数器再暴露给 Swift；本机无 macOS 工具链无法验证 ObjC 改动，留待有编译环境时做） |
| WP4.3 跳板链路 | `RDMachine.resolvedJumpChain` 已有：补 `JumpChainFormatter` 生成 `本机名 → 跳板1 → 跳板2 → 目标` 展示文案（起点是本机设备名，取不到时才退回本地化的「This Mac」，不再是写死的字符串），并检查环路 / 自引用 | `Machine/JumpChainFormatter.swift` | `JumpChainFormatterTests` | 🟡（格式化与环路检查完成；链路拓扑可视化界面未做） |

## 未交付清单（后续阶段第一件事）

1. WP4.2 隧道流量统计（需改 `External/NSRemoteShell` 的 ObjC 转发循环）。
2. WP2.3 Tmux SwiftUI 浏览器与持久化会话模式入口。
3. WP3.1 片段参数填表界面；WP3.3 命令历史检索面板；WP1.3 iOS 侧延迟展示；WP1.4 错误分类接入连接失败界面；WP4.3 链路拓扑图。
4. WP3.4 应用内分屏（独立立项）；WP3.5 外接键盘 HUD。
5. `upstream-sync-check.yml` 尚未在 Actions 上实跑（需在默认分支或手动 `workflow_dispatch`）。

## 验收方式

- 本地为 Linux 容器（无 Xcode / 模拟器），所有编译与测试由 GitHub Actions 执行：`swift-tests`（`swift test` 全部包）、`build-simulator`（iOS 模拟器构建）、`build-macos`（本阶段新增，非 tag 的 push / PR 均编译 macOS Debug）。
- 无真机 SSH 主机：单测使用 mock 与纯函数（解析器、策略、格式化器、分类器、存储）。

## 复审修复（阶段一合入 main 前）

| 项 | 修复 | 测试 |
|---|---|---|
| P1-1 命令历史写入磁盘 | `CommandHistoryStore.shared` 改为 `file: nil` 仅内存（`persistsToDisk` 可查），持久化需显式传文件 URL；新增 `SecretPromptGate` 识别密码 / 口令类提示（含多语言与 ANSI 颜色），提示期间输入的字符不进入行追踪器 | `CommandHistoryTests`、`SecretPromptGateTests` |
| P1-2 本地化 | 新增的 `String(localized:)` 文案补入双端 `Localizable.xcstrings` 的 5 个语种（en / zh-Hans / zh-Hant / ja / ko）：新键 27 条，另 2 条重连提示键原本已在词典中；插值键按 `%lld` 记 | — |
| P1-3 tmux 未知状态 | `TmuxParser.parseAvailability` / `TmuxController.availability()` 返回可选值：未连接、未认证、空回答或无法识别的输出为 nil（未知），只有明确的 `tmux-missing` / command not found 才是「未安装」 | `TmuxTests` |

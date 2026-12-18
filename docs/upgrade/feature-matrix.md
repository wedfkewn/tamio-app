# Tamio 功能对照表（三仓库只读审计结论）

- 审计对象：Tamio 主线 `wedfkewn/tamio-app` `main` @ `0c805ec`（v0.10.2，代码与上游 v0.10.0 相同，仅品牌/链接不同）
- 上游对照：`zxfccmm4/tamio` `main` @ `2fa45f8`（v0.10.0）
- 参考对照：`lollipopkit/ServerBox`（Flutter + Rust，**AGPL-3.0**，只做功能对照；不复制源代码、不照搬界面）
- 审计方式：只读代码扫描 + 关键路径逐文件核对 + 两份只读深度审计报告（Tamio 六阶段 / ServerBox 六维度）

图例：✅ 已完整实现　🟡 已实现但需要完善　⬜ 尚未实现　⛔ 受系统限制

## 总览

| 阶段 | ✅ | 🟡 | ⬜ | 结论 |
|---|---:|---:|---:|---|
| 一 SSH 核心 | 14 | 8 | 20 | 连接管理基础扎实；**Tmux 全新**、分屏/命令历史/参数模板缺失、隧道缺统计与冲突检测 |
| 二 可视化运维 | 0 | 2 | 30+ | **几乎全部空白**：systemd / cron / 防火墙 / 包管理 0 行；Docker 仅容器列表+启停 |
| 三 监控 | 10 | 5 | 5 | 基础最好：合并采集、自适应调频、Swift Charts、多机总览均有；缺温度/频率/SMART/在线用户/阈值告警/历史落盘 |
| 四 SFTP | 5 | 7 | 6 | 分块续传、原子写、冲突检测、编辑器高亮都在；缺压缩解压/预览/收藏/搜索/chmod 界面/上传续传/暂停 |
| 五 网络与 Tailscale | 0 | 1 | 3 | **全部空白**：Tailscale 仅 CGNAT 识别；网络工具 0；Mosh 0（且 iOS 后台受限） |
| 六 Apple 原生 | 8 | 4 | 4 | Live Activity / App Intents / 应用锁(iOS) / Keychain / iCloud / 菜单栏 / 深色 已有；缺首页小组件、Spotlight、iPad 多窗口、Handoff |

---

## 第一阶段：SSH 核心能力增强

### 1. 连接管理

| 需求 | 现状 | 证据 / 说明 |
|---|---|---|
| 自动断线重连 | 🟡 | `TerminalContext.reconnectIfNeeded` 断线/连接失败自动重连（原：3 次、固定 10s）；`PortForwardContext` 循环重连；iOS 网络切换触发重连。macOS 无网络切换触发 |
| 指数退避重连 | ✅→ 本阶段补齐 | 原全仓无退避（固定 10s / 3s）；本阶段 `ReconnectPolicy` 已接管终端与隧道 |
| SSH KeepAlive | ✅ | `NSRemoteShell.m`：`libssh2_keepalive_config(session, 0, 10)`；`GenericNetworking.m`：`SO_KEEPALIVE` / `TCP_KEEPALIVE` / `TCP_KEEPINTVL` / `TCP_KEEPCNT` |
| 网络切换检测 | 🟡→ 本阶段补齐 | iOS `NetworkPathWatcher`（`NWPathMonitor`，0.4s 防抖）；本阶段提升为共享模块并接入 macOS |
| 前后台生命周期 | 🟡 | iOS `BackgroundGraceController` / `KeepAwakeController` / `LiveStatusCenter.setPaused`；受 iOS 后台约 30 秒限制 ⛔（长连接无法后台常驻） |
| 多连接并发管理 | ✅ | 终端多会话、`MonitorSession` 槽位、`SSHConnectionPool`（idle 8 / TTL 60s） |
| 连接延迟检测 | ✅→ 本阶段补齐 | 原无：本阶段 `TCPLatencyProbe` + `ConnectionLatencyStore` |
| SSH Host Key 校验 | ✅ | `KnownHosts` + `hostKeyVerifier` / `hostKeyPreference`（TOFU、变更拒绝、多跳独立校验） |
| 连接异常分类与诊断 | 🟡→ 本阶段补齐 | 原仅有 `.exited/.dropped/.connectFailed/.authFailed` 与诊断日志；本阶段 `SSHErrorClassifier` 细分 10 类并给建议 |
| 连接历史记录 | ✅ | `TamioStore.recentRecord`（`RecentConnection`）持久化最近连接 |

### 2. Tmux 管理（全新，⬜）

自动检测 tmux、会话创建/查看/重命名/连接/关闭、窗口与窗格查看、断线恢复、与主机关联、普通 SSH 与持久化会话两种模式、不强制安装 tmux —— 原仓库 **0 行实现**（仅键盘栏一个 "Vim / Tmux" 预设名）。本阶段新增 `TamioModule.Tmux` 模块（模型 / 解析 / 命令构造 / 控制器）。

### 3. 终端增强（Ghostty）

| 需求 | 现状 | 说明 |
|---|---|---|
| 多标签页 | ✅ | macOS `TerminalPage`/`TerminalTabSwitcher`；iOS `TerminalManager` + 多窗口场景 |
| iPad / macOS 分屏 | ⬜ | 无 Split Pane；`ConfigKeybindingEditor` 隐藏了 Ghostty splits 快捷键 |
| 终端内容搜索 | ✅ | `MacTerminalFindBar` / iOS `TerminalFindBar` |
| 命令历史 | ✅→ 本阶段补齐 | 原仅依赖远端 shell；本阶段新增客户端 `CommandHistoryStore` |
| 自定义快捷键栏 | ✅ | `KeyboardBarStore` / `KeyboardBarEditorSheet`（Standard / Developer / Vim-Tmux / Compact） |
| 终端主题与字体 | ✅ | `TamioTerminal` Ghostty 配置体系 |
| 快捷命令收藏 | 🟡→ 本阶段补齐 | `RDSnippet` 分组 + 终端侧栏/弹窗插入；本阶段增加 `isPinned` 置顶收藏 |
| 命令参数模板 | ✅→ 本阶段补齐 | 原 `RDSnippet.code` 纯文本；本阶段 `SnippetTemplate`（`{{param}}` / `{{param:default}}`） |
| 批量执行（执行前确认） | ✅ | macOS `BatchRunSheet`、iOS `SnippetExecuteView`，执行前二次确认 |
| 外接键盘适配 | 🟡 | `isSoftwareKeyboardLocked` 等；缺 iOS `UIKeyCommand` 发现 HUD —— 后续提交 |

### 4. SSH 隧道

| 需求 | 现状 | 说明 |
|---|---|---|
| Local / Remote / Dynamic(SOCKS5) | ✅ | `RDPortForward.ForwardOrientation` + `PortForwardContext` |
| 配置持久化 | ✅ | `TamioStore.portForwardGroup` |
| 启动 / 停止 / 重连 | ✅ | `PortForwardBackend` + `PortForwardContext`；本阶段退避策略升级 |
| 流量统计 | ❌ 尚未实现 | 原无字节计数；计划中的 `PortForwardTraffic` 本阶段未做（数据通路在 ObjC 的 NSRemoteShell 里，无 macOS 工具链无法验证改动） |
| 端口冲突检测 | ✅→ 本阶段补齐 | 原无；本阶段 `PortForwardValidator` |
| 运行状态展示 | ✅ | `PortForwardPresentation` 状态点 + 文案 |
| 跳板机链路可视化 | 🟡→ 本阶段补齐 | 多跳 `jumpHostIDs` / `resolvedJumpChain` 已有；本阶段 `JumpChainFormatter`（链路文案、环路检查），界面接入后续 |

---

## 第二阶段：服务器可视化运维（几乎全新）

| 需求 | 现状 | 说明 |
|---|---|---|
| Docker 容器列表 / 启停 / 重启 | 🟡 | `ServerInspector`（`docker ps -a`、`docker stats`、`docker logs -f` / `exec -it` 跳终端）；macOS `MacContainersTab` 只有列表 + 启停 |
| 容器创建 / 删除、镜像 / 网络 / 卷 / Compose、详情 | ⬜ | 无 |
| Podman 自动识别 | ⬜ | 仅 `command -v docker` |
| Systemd（列表 / 启停 / 自启 / journalctl / 依赖） | ⬜ | 0 行（仅出现在 AI skill 文本与 `CommandRiskClassifier` 正则） |
| 进程管理 | 🟡 | 有 `ps` 列表、排序、搜索、SIGTERM/SIGKILL（`ServerInspector` 有确认弹窗，macOS `MacProcessesTab` 无）；缺运行时间、进程树、详情、任意信号、nice |
| 定时任务（crontab / systemd timer / Cron 可视化 / 下次执行） | ⬜ | 0 行 |
| 防火墙（UFW / firewalld / nftables / 防锁死 / 回滚） | ⬜ | 0 行 |
| 软件包管理（apt / pacman / dnf / 搜索 / 可更新 / 安装卸载 / 日志 / 交互回退终端） | ⬜ | 0 行（ServerBox 也缺通用包管理 UI） |

## 第三阶段：服务器监控增强

| 需求 | 现状 | 说明 |
|---|---|---|
| CPU 总占用 / 各核心 | ✅ | Linux `/proc/stat`；Darwin 不伪造单核 |
| CPU 温度 / 频率 | ⬜ | `MachineStatus` 无采集 |
| 内存 / Swap | ✅ | `/proc/meminfo`、`sysctl` + `vm_stat` |
| 磁盘容量 + 读写速率 | ✅ | `df -Pk` + `/proc/diskstats` 双采样 |
| 网络实时速率 + 累计流量 | ✅ | `/proc/net/dev`、`netstat -ibn` |
| 系统负载 / 运行时间 | ✅ | `/proc/loadavg`、`/proc/uptime`、`kern.boottime` |
| GPU 占用 / 显存 / 温度 | 🟡 | 仅 NVIDIA `nvidia-smi`（缺温度字段）；无 AMD / Intel / Apple |
| 在线用户 | ⬜ | 未采集 `who` / `w` |
| 磁盘 SMART | ⬜ | 未集成 `smartctl` |
| 系统版本与硬件信息 | 🟡 | 有发行版 / hostname / 核数 / GPU 型号；缺 CPU 型号、内核、架构、主板/BIOS |
| 合并采集命令 | ✅ | `ServerStatus.monitorScript` 单次 exec 分节输出 |
| 独立采样频率 / 前后台调频 | ✅ | `MonitorSession`、`LiveStatusCenter` |
| 本地历史缓存 | 🟡 | `MonitorHistory` 仅内存（60 样本），未落盘 |
| Swift Charts 趋势图 | ✅ | macOS `MacChartsDashboard` / iOS `ServerChartsView` |
| 多服务器总览 | ✅ | `HomeOverviewDashboard` + 3D 地球 |
| 阈值告警 | 🟡 | 有颜色阈值，无用户自定义规则 / 主动通知 |
| 缺失不伪造 | ✅ | `nil` / `.unavailable` / "—" |

## 第四阶段：SFTP 文件管理增强

| 需求 | 现状 | 说明 |
|---|---|---|
| 多选 / 批量上传下载 / 队列 / 并发 | ✅ | `TransferQueue`（并发 2；≥4 MiB 下载 4 路分块） |
| 拖拽 | 🟡 | macOS 有；iOS 无系统级拖拽 |
| 暂停 / 取消 | 🟡 | 有 cancel / retry；无 pause |
| 断点续传 | 🟡 | 下载有（`.tamio-part` 清单）；上传无 |
| 进度 / 速率 / ETA | ✅ | `RollingSpeedMeter` |
| 权限与所有者 | 🟡 | 展示 POSIX 字符串、保存保留权限；无 chmod / chown 界面 |
| 文件搜索 / 远程收藏 / 压缩解压 | ⬜ | 均无（ServerBox 也无归档压缩） |
| 图片 / PDF / 音视频 / Markdown 预览 | ⬜ | 仅 ≤4 MiB 文本编辑器（macOS 可外部打开） |
| 在线编辑（高亮 / 行号 / 查找 / 冲突检测） | 🟡 | `TamioEditor`（Runestone + TreeSitter）+ SHA-256 冲突检测 + 原子写；缺保存前远端 `.bak` 备份，移动端缺替换 |
| iOS 分享 / 文件 App | 🟡 | `UIDocumentPicker` 导入 + `UIFileSharingEnabled`；缺 `ShareLink` / `UIActivityViewController` 导出与 FileProvider |
| 未上传成功不显示保存成功 | ✅ | `writeTextDocument` 严格 `guard staged` 后才更新 UI |

## 第五阶段：网络与 Tailscale

| 需求 | 现状 | 说明 |
|---|---|---|
| Tailscale IP / MagicDNS 主机名 | 🟡 | 仅 CGNAT 段识别 + `"none"` 认证；无 MagicDNS 解析辅助 |
| 设备发现 / 一键导入 / 在线状态 / 多地址自动选路 | ⬜ | 无（需用户自己的 Tailscale API token / 本地 CLI） |
| 网络工具（ping / DNS / traceroute / TCP 端口 / 延迟监控 / SSH 诊断 / 网络信息） | ⬜ | 仅诊断日志查看器；iOS 无特权 ICMP 可用 `NWConnection` 替代 ⛔ 部分 |
| Mosh | ⬜ | 0 行；iOS 后台 UDP 保活受限 ⛔（需技术验证后可选集成） |

## 第六阶段：Apple 原生体验

| 需求 | 现状 | 说明 |
|---|---|---|
| WidgetKit 首页小组件 | ⬜ | `TamioMobileWidgets` 目前只有 Live Activity |
| ActivityKit 灵动岛 / 实时活动 | ✅ | `TamioSessionAttributes` + `SessionActivityController` |
| App Intents（Siri / 快捷指令） | ✅ | `OpenServerTerminalIntent`、`RunSSHCommandIntent` 等 |
| Face ID / Touch ID 应用锁 | 🟡 | iOS `AppLockManager` 完整；macOS 无 |
| Keychain | ✅ | `Foundation/Keychain` + `SyncKeychain` |
| Spotlight 主机搜索 | ⬜ | 无 `CoreSpotlight` |
| iCloud 配置同步 | ✅ | `CloudSync` + `SyncCipher`（E2EE） |
| iPad 多窗口 | ⬜ | 单 `WindowGroup`，Info.plist 未开 `UIApplicationSupportsMultipleScenes` |
| macOS 菜单栏状态 | ✅ | `MacStatusItem` |
| 深浅色主题 / 原生通知 | 🟡 | 主题 ✅；iOS 端缺本地通知调度 |
| Handoff | ⬜ | 无 `NSUserActivity` |

## 架构与安全（审计结论）

- 分层：`TamioModule`（Store / Sync / Terminal / FileTransfer / PortForward / Snippet / Agent / Diagnostics）→ `MachineStatus`（采集解析）→ `MachineStatusView`（监控 UI）→ `TamioTerminal`（Ghostty）→ 双端 App。新增能力优先落 `TamioModule` 纯逻辑，可被 SwiftPM 单测覆盖。
- 并发：Swift 6 严格并发；`@MainActor` 管 UI 状态，`OSAllocatedUnfairLock` / `NSLock` 保护跨线程状态；桥接 ObjC（NSRemoteShell / Ghostty）处仍有 `@unchecked Sendable` 过渡。
- 命令转义：`AgentRunner.wrap`、`FileTransferPage.shellQuote` 等已有单引号转义；`CommandRiskClassifier` 做风险分级。新增模块一律经 `ShellQuote` / 显式参数白名单构造命令。
- 最小权限：SFTP 提权按需、会话级显式确认；`sudo` 默认关闭，无自动免密配置。
- 上游同步：`Workflow/Scripts/port-upstream.sh` 为更早的 Rayon 上游迁移脚本；对 `zxfccmm4/tamio` 的同步机制见 `docs/upstream-sync.md`。

## 与 ServerBox 的差异（只读对照）

- ServerBox 有而 Tamio 没有（可借鉴功能点，Swift 独立实现）：Docker/Podman 完整管理、systemd/procd/OpenRC 服务管理、进程防误杀、Crontab 管理、UFW/firewalld 管理、分层合并采集的扩展指标（温度等）、内置 Tailscale、Mosh、Watch 应用、FileProvider 扩展、桌面小组件。
- Tamio 有而 ServerBox 没有：原生 Ghostty 终端、本地终端、iCloud 端到端加密同步、3D 地球总览、App Intents、SFTP 分块断点续传与原子写冲突检测、多跳 ProxyJump 链路。
- ServerBox 为 AGPL：**只做功能对照，不读取/不复制其源代码到本仓库**。

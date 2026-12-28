# 自定义功能清单（上游合并时逐项核对）

这份清单列出本仓库相对上游 `zxfccmm4/tamio` 的自定义改动与新增功能。每次同步上游后按表核对：
若某项被覆盖或丢失，视为回归，必须恢复后才能合并到 `main`。

## 品牌与发行（v0.10.1 / v0.10.2，提交 11284b0、0c805ec）

| 项 | 位置 |
|---|---|
| 仓库 / 更新源 / Release 链接 → `wedfkewn/tamio-app` | `GitHubReleaseUpdater.defaultRepository`、`Application/Tamio/macOS/Info.plist`（`SUFeedURL`）、`WhatsNew`、`Workflow/Scripts/appcast.sh`、`AgentBridge` skill URL |
| 关于页 / 设置页 / 本地化（5 语种）作者信息 → `wedfkewn`，并致谢上游 `zxfccmm4/tamio` 与 `missuo/tamio` | `Application/Tamio/Interface/Setting/*`、`TamioMobile/.../AboutView.swift`、`Localizable.xcstrings` |
| README / website / LICENSE / EULA 版权行 | `README.md`、`README.zh-CN.md`、`website/`、`LICENSE` |

## 稳定性修复（v0.10.1）

| 项 | 位置 |
|---|---|
| `TamioTerminal` 本地化测试 fixture（SwiftPM 下读 xcstrings 生成 .strings） | `Foundation/TamioTerminal/Tests/TamioTerminalTests/LocalizationFixture.swift` |
| `TerminalPresentation` 在主 actor 上释放（修 `testLastSessionReferenceMayBeReleasedBySSHWorker` SIGTRAP） | `Foundation/TamioTerminal/.../MainActorBox.swift` 等 |

## 第一阶段：SSH 核心能力增强

| 功能 | 位置 |
|---|---|
| 指数退避重连策略 `ReconnectPolicy` | `Foundation/TamioModule/Sources/TamioModule/Connection/ReconnectPolicy.swift`；`TerminalContext`、`PortForwardContext` |
| 共享网络切换检测 `NetworkPathWatcher`（iOS → 双端） | `Foundation/TamioModule/Sources/TamioModule/Connection/NetworkPathWatcher.swift`；`Application/Tamio/.../TerminalManager.swift` |
| 连接延迟检测 `TCPLatencyProbe` / `ConnectionLatencyStore` | `Foundation/TamioModule/Sources/TamioModule/Connection/` |
| SSH 连接异常分类 `SSHErrorClassifier` | `Foundation/TamioModule/Sources/TamioModule/Diagnostics/SSHErrorClassifier.swift` |
| Tmux 管理模块 `TmuxModels` / `TmuxParser` / `TmuxCommands` / `TmuxController` | `Foundation/TamioModule/Sources/TamioModule/Tmux/` |
| 片段参数模板 `SnippetTemplate`、置顶收藏 `RDSnippet.isPinned` | `Foundation/TamioModule/Sources/TamioModule/Snippet/` |
| 命令历史 `CommandHistoryStore` | `Foundation/TamioModule/Sources/TamioModule/Terminal/CommandHistoryStore.swift` |
| 隧道端口冲突检测 / 跳板链路文案 | `Foundation/TamioModule/Sources/TamioModule/PortForward/PortForwardValidator.swift`、`Machine/JumpChainFormatter.swift` |
| 命令输入行追踪 `TerminalInputLineTracker`、Shell 单引号转义 `ShellQuote` | `Foundation/TamioModule/Sources/TamioModule/Terminal/`、`Utils/ShellQuote.swift` |
| macOS 编译任务（非 tag push / PR） | `.github/workflows/ios.yml`（`build-macos` job） |
| 上游同步检测工作流 | `.github/workflows/upstream-sync-check.yml`、`docs/upstream-sync.md` |
| 命令历史仅内存 + 密码提示不记录 `SecretPromptGate` | `Foundation/TamioModule/Sources/TamioModule/Terminal/` |

## 第二阶段：服务器可视化运维

| 功能 | 位置 |
|---|---|
| 进程列表解析（含 startTag 防误杀）、进程树、运行时间、信号与 nice 命令 | `Foundation/TamioModule/Sources/TamioModule/Processes/` |
| Systemd 服务与 journalctl 模块（`SystemdUnit` / `JournalEntry` / 解析 / 命令 / 控制器） | `Foundation/TamioModule/Sources/TamioModule/Systemd/` |
| macOS 进程页：共享解析、Uptime 列、信号二次确认 | `Application/Tamio/Interface/Monitor/MacProcessesAndContainers.swift` |
| Docker / Podman 模块（引擎识别三态、容器列表/启停/日志/详情、stats、镜像、网络、卷、Compose） | `Foundation/TamioModule/Sources/TamioModule/Containers/` |
| 定时任务模块（Cron 表达式与下次执行时间、Crontab 文档往返编辑、原子替换+校验和冲突检测、Systemd Timer 列表） | `Foundation/TamioModule/Sources/TamioModule/Cron/` |
| 防火墙模块（UFW / firewalld / nftables 四态识别、规则解析、端口与 IP 校验、防锁死、快照 + setsid 60 秒自动回滚） | `Foundation/TamioModule/Sources/TamioModule/Firewall/` |
| 软件包管理模块（apt / pacman / dnf 识别、已装与可更新列表、包名白名单、非交互命令、需交互提示识别） | `Foundation/TamioModule/Sources/TamioModule/Packages/` |
| `ps` 统一 `LC_ALL=C`、`SystemdController.journal` 未知返回 `nil`（P2-1） | `Processes/ServerProcess.swift`、`Processes/ProcessCommands.swift`、`Systemd/SystemdController.swift` |


## 第三阶段：服务器监控增强

| 功能 | 位置 |
|---|---|
| 扩展监控解析：thermal_zone / hwmon 温度、cpufreq / cpuinfo 频率、who 在线用户、uname / cpuinfo / DMI 硬件、DRM GPU 温度 | `Foundation/MachineStatus/Sources/MachineStatus/SSI+ExtendedMetrics.swift` |
| GPU 温度列 `temperature.gpu` | `Foundation/MachineStatus/Sources/MachineStatus/SSI+GraphicsInfo.swift` |
| 扩展探针脚本 `extendedScript` / `smartScript` 与 `requestExtendedInfo` / `requestSmartInfo` | `Foundation/MachineStatus/Sources/MachineStatus/SSI+ExtendedMetrics.swift` |
| 快慢分离采样节奏 `MonitorCadence` 与 `MonitorSession.refreshSlowInfo` | `Foundation/MachineStatusView/Sources/MachineStatusView/MonitorCadence.swift`、`MonitorSession.swift` |
| `MonitorHistory` 240 点 / 7 天 + 本地 JSON 持久化 `MonitorHistoryStore` | `Foundation/MachineStatusView/Sources/MachineStatusView/MonitorHistoryStore.swift` |
| 阈值告警 `MonitorThresholds` / `MonitorAlertEvaluator` / `MonitorThresholdStore` / `MonitorThresholdCenter` | `Foundation/MachineStatusView/Sources/MachineStatusView/MonitorAlerts.swift` |
| iOS 监控扩展卡片（温度与频率图表、在线用户、SMART、硬件） | `Application/TamioMobile/TamioMobile/Interface/Monitor/MonitorExtendedSections.swift` |
| iOS 阈值告警配置、banner 与总览告警卡 | `Application/TamioMobile/TamioMobile/Interface/Monitor/MonitorAlertsView.swift`、`MonitorView.swift`、`MobileHomeOverviewDashboard.swift` |
| 阶段二审查 P2：`opsWithShell` 单一总超时、nft 空规则集 `.rules([])` | `Application/TamioMobile/.../ServerTools/OpsSupport.swift`、`Foundation/TamioModule/.../Firewall/FirewallController.swift` |

## 第四阶段：SFTP 文件管理增强

| 功能 | 位置 |
|---|---|
| 传输暂停 / 恢复与上传断点续传（`.tamio-part` + `UploadResume` 决策 + 账本） | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/UploadResume.swift`、`TransferQueue.swift` |
| 远程搜索（`RemoteFileSearch` 通配匹配 + `find` 命令构造/解析） | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/RemoteFileSearch.swift` |
| 远程收藏夹（按服务器持久化 `RemoteFavoritesStore`） | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/RemoteFavorites.swift` |
| 权限与所有者（`RemoteFilePermissions`、`RemoteFileAttributeCommands`、`RemoteBrowser.setPermissions/changeOwner`） | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/RemoteFilePermissions.swift`、`FileBrowser.swift` |
| 远程压缩 / 解压（zip / tar.gz / tar.bz2 / tar.xz） | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/RemoteArchive.swift` |
| 富媒体 / Markdown 预览（`RemotePreviewKind`、`downloadForPreview`、`RemoteFilePreviewView`） | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/{RemoteArchive.swift,FileTransferContext+Preview.swift}`、`Application/TamioMobile/.../FileTransfer/RemoteFilePreviewView.swift` |
| 在线编辑：保存前 `.bak` 备份、查找替换 `TextFindReplace` | `FileTransferContext+Editing.swift`、`TextFindReplace.swift`、`RemoteFileEditorView.swift` |
| iOS 分享 / 拖拽 / 权限与压缩界面 | `Application/TamioMobile/.../FileTransfer/{RemoteFileToolsView.swift,FileTransferView.swift}` |
| 统一命令退出码 `RemoteCommandExit` / `RemoteCommandRunner` | `Foundation/TamioModule/Sources/TamioModule/FileTransfer/RemoteCommandExit.swift` |

## 第五阶段：网络与 Tailscale

| 功能 | 位置 |
|---|---|
| Tailscale 地址规则（100.64.0.0/10、`*.ts.net`）、严格 IPv4 与 hostname 校验 | `Foundation/TamioModule/Sources/TamioModule/Networking/NetworkAddressRules.swift` |
| Tailscale 授权 API 设备列表（Bearer token，失败映射）与设备模型 / 解析 | `Foundation/TamioModule/Sources/TamioModule/Networking/TailscaleAPIClient.swift`、`TailscaleModels.swift` |
| Tailscale token 存 Keychain；设备一键导入为 SSH 主机（Tailscale IP + MagicDNS 备用） | `Networking/TailscaleTokenStore.swift`、`Networking/TailscaleModels.swift`（`TailscaleImporter`） |
| 多地址（公网 / 局域网 / Tailscale）：`MachineEndpoint`、`RDMachine.alternateEndpoints`、候选列表 | `Networking/MachineEndpoint.swift`、`Interface/Machine/EditMachineView.swift` |
| 自动选择最快地址（并发 TCP 探测 + 300 秒选择存储）与 SSH 层接线 | `Networking/AddressSelection.swift`、`Utils/NSRemoteShell+Tamio.swift`、`Interface/Terminal/TerminalManager.swift` |
| DNS 查询、TCP 端口测试、延迟监控（`LatencyMonitorCenter` → `ConnectionLatencyStore`）、SSH 连接诊断四步 | `Networking/{DNSLookup,PortConnectivity,LatencyMonitorCenter,SSHConnectionDiagnostics}.swift` |
| 本机网络信息、远程接口 / 路由解析、远程 Ping / Traceroute 命令校验与转义 | `Networking/{LocalNetworkInfo,RemoteNetworkInfo,NetworkProbeCommands}.swift` |
| iOS Network Tools / Tailscale 页面与服务器菜单入口、Other Addresses 编辑 | `Application/TamioMobile/.../ServerTools/{NetworkToolsView,TailscaleView,ServerToolsView}.swift`、`ServersView.swift` |
| Mosh 评估（不引入） | `docs/upgrade/phase-5-mosh-eval.md` |

## 第六阶段：Apple 原生体验

| 功能 | 位置 |
|---|---|
| `TamioNative` 共享纯逻辑包（Deep Link / Widget 快照 / Spotlight 记录 / Live Activity 状态模型）+ 15 个单测 | `Foundation/TamioNative/` |
| WidgetKit 服务器状态小组件（small / medium / 锁屏） + App Group 脱敏快照 + `WidgetSnapshotPublisher` | `TamioMobileWidgets/TamioServerStatusWidget.swift`、`TamioMobile/Application/WidgetSnapshotPublisher.swift`、`TamioMobile.entitlements`、`TamioMobileWidgets.entitlements` |
| ActivityKit：传输进度 / 批量命令 / 运维任务三套 Live Activity 与共享 attributes | `TamioMobile/SharedActivity/Tamio{Transfer,Batch,Ops}Attributes.swift`、`TamioMobileWidgets/TamioActivityWidgets.swift`、`TamioMobile/Application/NativeActivityCenters.swift` |
| App Intents 补全：Run Favorite Snippet / Get Server Status / Open Remote Directory（+ App Shortcuts 短语） | `TamioMobile/Application/TamioShortcuts.swift` |
| Deep Link 路由 `TamioDeepLink`（server detail / terminal / files?path / session / assistant）与 `TamioMobileApp` 接入、`ServerActions.openDetail/openFiles` | `Foundation/TamioNative/Sources/TamioNative/TamioDeepLink.swift`、`TamioMobileApp.swift`、`ServersView.swift` |
| Spotlight 主机索引 `HostSpotlightIndexer` + `SpotlightHostRecord` + 点击跳转 | `TamioMobile/Application/HostSpotlightIndexer.swift`、`Foundation/TamioNative/Sources/TamioNative/SpotlightHostRecord.swift` |
| iOS 本地通知 `NativeNotificationCenter` + `TransferQueue.onJobEnded` | `TamioMobile/Application/NativeNotificationCenter.swift`、`TamioModule/FileTransfer/TransferQueue.swift` |
| iPad 多窗口（`UIApplicationSupportsMultipleScenes` 已开，manifest 核对） | `Application/TamioMobile/project.yml` |
| 阶段五审查 P2 修复（延迟监控 token、onDisappear 停止、诊断统一 dialTarget + Target 行、NSLocalNetworkUsageDescription） | `Networking/LatencyMonitorCenter.swift`、`NetworkToolsView.swift`、`SSHConnectionDiagnostics.swift`、`project.yml` |
| Handoff 评估（不接入） / 终版文档 | `docs/upgrade/phase-6-handoff-eval.md`、`phase-6-plan.md`、`feature-matrix.md`、`architecture.md`、`known-limitations.md` |

## 主页外网应用连通性与延迟检测（iOS / iPadOS）

| 功能 | 位置 |
|---|---|
| 远端无代理连通性探测模块（模型/默认清单含 Telegram DC1–DC5、严格 URL 与 `host:port` 安全校验、单脚本限并发探针与解析、UserDefaults 持久化、`NSRemoteShell` 执行器） | `Foundation/TamioModule/Sources/TamioModule/Connectivity/` |
| 主页「节点一览」外网应用连通性卡片与详情/自定义目标管理页（仅 iOS / iPadOS，复用 `MonitorSession.withShell`） | `Application/TamioMobile/TamioMobile/Interface/Navigator/{MobileAppConnectivityCard,MobileAppConnectivityDetailView}.swift`、`MobileHomeOverviewDashboard.swift` |
| 单元测试（URL/TCP 防注入校验、命令构造与 `ShellQuote`、HTTP/TCP/失败分类/缺失工具解析、持久化） | `Foundation/TamioModule/Tests/TamioModuleTests/AppConnectivityTests.swift` |
| iOS 5 语种本地化（+70 条）与功能文档 | `Application/TamioMobile/TamioMobile/Resources/Localizable.xcstrings`、`docs/upgrade/app-connectivity.md` |

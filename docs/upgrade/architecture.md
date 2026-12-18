# Tamio 架构说明（六阶段升级终版）

本文描述「Tamio 功能完善与原生体验升级」完成后的工程结构与关键设计。基线：`main` 含阶段一～六全部交付。

## 1. 仓库布局

| 路径 | 角色 |
|---|---|
| `Foundation/TamioModule` | 共享业务层：Store / Machine / Snippet / Terminal 上下文 / FileTransfer / PortForward / Connection / Diagnostics / Tmux / Systemd / Processes / Containers / Cron / Firewall / Packages / Networking / Sync / Import / Updates |
| `Foundation/MachineStatus` | SSH 监控采集与解析（`/proc`、`nvidia-smi`、`thermal_zone`、`hwmon`、`cpufreq`、`who`、`smartctl`、硬件信息） |
| `Foundation/MachineStatusView` | 监控会话与呈现：`LiveStatusCenter`、`MonitorSession`、`MonitorCadence`、`MonitorHistoryStore`、`MonitorAlerts`、`ServerStatus` 扩展 |
| `Foundation/TamioTerminal` | Ghostty 终端绑定与界面桥 |
| `Foundation/TamioNative` | 阶段六新增的**纯逻辑**共享包：Deep Link、Widget 快照、Spotlight 记录、Live Activity 状态模型（无 UI、无平台依赖，可在 Linux 上 `swift test`） |
| `Foundation/TamioAssistant`、`Packages/AssistantKit` | 现有 AI 模块（保留现状，不再投入，**禁止新增 AI**） |
| `Foundation/TamioDesign`、`TamioEditor`、`Keychain`、`SymbolPicker`、`SPIndicator` 等 | 既有通用组件（设计系统、编辑器、钥匙串） |
| `Application/TamioMobile` | **主力产品**：iPhone / iPad App（SwiftUI，iOS 17+），含 `TamioMobileWidgets` WidgetKit + ActivityKit 扩展 |
| `Application/Tamio` | macOS App（**冻结**：仅保持原代码可编译，不做新增功能） |
| `docs/upgrade/` | 各阶段计划、功能对照、架构、已知限制 |
| `.github/workflows/ios.yml` | CI：`swift-tests` + `build-simulator`（push / PR）；`build-macos` 仅 `workflow_dispatch`；tag 发版构建保留 |

## 2. 分层与依赖方向

```
Application/TamioMobile (SwiftUI 界面, @MainActor)
  ├─ TamioMobileWidgets 扩展（WidgetKit / ActivityKit 视图，读 App Group 快照）
  ├─ TamioNative（Deep Link / Widget 快照 / Spotlight 记录 / Live Activity 模型）
  ├─ MachineStatusView（LiveStatusCenter / MonitorSession / 阈值 / 历史）
  ├─ TamioModule（Store / 连接 / 运维 / SFTP / 网络）
  ├─ TamioTerminal（Ghostty）
  └─ 既有组件（TamioDesign / TamioEditor / Keychain …）

Foundation 各 SwiftPM 包互不依赖 UI 框架（除 MachineStatusView 的 SwiftUI 呈现外）
```

- 纯逻辑（解析 / 命令构造 / 校验 / 状态机）全部下沉到 `Foundation/`，由 SwiftPM 单测覆盖。
- 只有 UI 接线与展示留在 `Application/TamioMobile`。
- `TamioNative` 的设计目标是**零第三方依赖、零平台 UI 依赖**：Widget 扩展和 App 共用同一份 Codable 模型，Linux 上也能跑单测。

## 3. 各阶段新增模块

| 阶段 | 模块 / 文件（`Foundation/TamioModule/Sources/TamioModule/…` 除非另注） |
|---|---|
| 一 SSH 核心 | `Connection/ReconnectPolicy.swift`（指数退避 + 抖动）、`Connection/NetworkPathWatcher.swift`（共享 `NWPathMonitor`）、`Connection/TCPLatencyProbe.swift` + `ConnectionLatencyStore`、`Diagnostics/SSHErrorClassifier.swift`、`Tmux/`（模型 / 解析 / 命令 / 控制器）、`Snippet/SnippetTemplate.swift`、`Terminal/CommandHistoryStore.swift` + `SecretPromptGate.swift` + `TerminalInputLineTracker.swift`、`PortForward/PortForwardValidator.swift`、`Machine/JumpChainFormatter.swift` |
| 二 可视化运维 | `Systemd/`、`Processes/`、`Containers/`、`Cron/`、`Firewall/`、`Packages/`；iOS `Interface/ServerTools/`（`ServerToolsView`、`ServicesView`、`JournalView`、`ProcessesView`、`ContainersView`、`CronView`、`FirewallView`、`PackagesView`、`OpsSupport`） |
| 三 监控增强 | `Foundation/MachineStatus/SSI+ExtendedMetrics.swift`（thermal / hwmon / cpufreq / who / 硬件 / DRM）、`SSI+GraphicsInfo.swift`（`temperature.gpu`）、`MonitorCadence`、`MonitorHistoryStore`（240 点 / 7 天 JSON 落盘）、`MonitorAlerts`（阈值存储 / 评估）、iOS `MonitorExtendedSections` + `MonitorAlertsView` + 舰队告警卡 |
| 四 SFTP | `FileTransfer/UploadResume.swift`（`.tamio-part` 续传）、`RemoteFileSearch.swift`、`RemoteFavorites.swift`、`RemoteFilePermissions.swift`、`RemoteArchive.swift`、`FileTransferContext+Preview.swift`、`FileTransferContext+Editing.swift`、`TextFindReplace.swift`、`RemoteCommandExit.swift`；iOS `RemoteFilePreviewView`、`RemoteFileToolsView`、`RemoteFileEditorView` 扩展 |
| 五 网络与 Tailscale | `Networking/NetworkAddressRules.swift`、`TailscaleAPIClient.swift`、`TailscaleTokenStore.swift`（Keychain）、`TailscaleModels.swift`（`TailscaleImporter`）、`MachineEndpoint.swift`、`AddressSelection.swift`、`DNSLookup.swift`、`PortConnectivity.swift`、`LatencyMonitorCenter.swift`、`SSHConnectionDiagnostics.swift`、`LocalNetworkInfo.swift`、`RemoteNetworkInfo.swift`、`NetworkProbeCommands.swift`；iOS `NetworkToolsView`、`TailscaleView`、编辑主机 Other Addresses |
| 六 Apple 原生 | `Foundation/TamioNative`：`TamioDeepLink`、`TamioWidgetSnapshot`、`SpotlightHostRecord`、`NativeActivityModels`；iOS：`WidgetSnapshotPublisher`、`NativeActivityCenters`（Transfer / Batch / Ops）、`NativeNotificationCenter`、`HostSpotlightIndexer`、`SharedActivity/Tamio{Transfer,Batch,Ops}Attributes`、`TamioMobileWidgets/TamioServerStatusWidget` + `TamioActivityWidgets`、`TamioShortcuts` 新 Intent、`TamioMobileApp` deep link / Spotlight 接入 |

## 4. 关键数据流

### 4.1 监控（阶段三）

1. `LiveStatusCenter` 为每台服务器保留一个 `MonitorSession`（`@MainActor`）。
2. `MonitorSession.updateLoop`：高频基础采样 → `ServerStatus` 解析（`MachineStatus`）；`refreshSlowInfo` 以独立非阻塞 `Task` 按 `MonitorCadence` 的慢节奏（扩展 30 s、SMART 5 min）执行扩展脚本，结果写回并推进 `lastExtendedAt` / `lastSmartAt`。
3. `MonitorHistoryStore` 在后台队列把 240 点 / 7 天历史写 JSON（`MonitorHistory` 原为内存 60 点）。
4. `MonitorThresholdCenter` / `MonitorAlertEvaluator` 比较阈值 → iOS 页面 banner + 总览卡片 + `NativeNotificationCenter` 本地通知。
5. 缺失数据一律 `.unknown` / `nil` / `—`，不填 0。

### 4.2 运维工具（阶段二）

`ServerToolsView` → 各工具 Model → `OpsSupport.opsWithShell`（单一 25 s 总预算）→ `MonitorSession.withShell`（复用监控会话已认证的 warm shell，不另开连接）→ `TamioModule` 的 Controller → 命令构造（`ShellQuote.single` + 参数校验）→ 解析器 → 三态结果。

- 所有破坏性操作：SwiftUI `confirmationDialog` / `alert` 二次确认。
- 防火墙写入：`snapshot` → 后台 `setsid` 60 秒回滚脚本（不依赖当前 SSH 通道）→ 倒计时 → `confirm` 保留。

### 4.3 SFTP（阶段四）

`TransferQueue`（并发 2）→ `TransferJob` 状态机（queued / running / paused / done / failed / cancelled）→ 上传走 `.tamio-part` + `UploadResume` 账本续传；`FileTransferContext` 负责 SFTP 会话；远端命令（chmod / chown / zip / tar）经 `RemoteFileAttributeCommands` / `RemoteArchive` 校验转义；预览走 `downloadForPreview` 临时目录（`.task` 解码，关闭清理）。

### 4.4 网络（阶段五）

`MachineEndpointResolver.dialTarget(for:)` 选出 dial 目标（`AddressSelectionStore` 缓存 300 s，`AddressAutoSelector` 并发 TCP 探测）；`NSRemoteShell.configured(for:)` 使用它；`SSHConnectionDiagnostics` 的 DNS / TCP / HostKey / 登录四步也用**同一个** dial 目标并在报告里写明。`LatencyMonitorCenter` 每 3 s 探测写 `ConnectionLatencyStore`。远程 ping / traceroute 经 `opsWithShell` 在服务器上执行，目标先校验再 `ShellQuote.single`。

### 4.5 Apple 原生（阶段六）

- **Widget**：`WidgetSnapshotPublisher`（每 15 s 或回前台）→ `TamioWidgetSnapshotStore.save`（App Group `group.sb.moe.tamio`，key `tamio.widget.snapshot.v1`）→ `WidgetCenter.reloadTimelines` → `TamioServerStatusWidget` 读快照渲染；`widgetURL` = `tamio://server/<id>/detail`。
- **Live Activity**：App 内 `TransferLiveActivityCenter`（1 s 轮询 `TransferQueue.shared.jobs`）/ `BatchLiveActivityCenter` / `OpsLiveActivityCenter`（token 防串）→ `Activity<T>.request/update/end`；扩展侧 `TamioActivityWidgets` 渲染锁屏 + 灵动岛。
- **App Intents / Deep Link**：`TamioAppShortcutsProvider` → 3 个新 Intent；`TamioDeepLink` 解析 URL → `TamioMobileApp.handleIncomingURL` → `ServerActions.openDetail / openFiles`。
- **Spotlight**：`HostSpotlightIndexer` 监听 `TamioStore.$machineGroup` → `SpotlightHostRecord.records(for:)` → `CSSearchableIndex.default().indexSearchableItems`；点击 → `onContinueUserActivity(CSSearchableItemActionType)` → `hostID(fromUniqueIdentifier:)` → `openDetail`。
- **本地通知**：`NativeNotificationCenter` 订阅 `TransferQueue.onJobEnded`（仅非前台）并每 10 s 检查阈值告警（`alertedKeys` 去重）。

## 5. 并发模型

- Swift 6 严格并发；UI / 可观察状态全部 `@MainActor`。
- 跨线程共享状态用 `OSAllocatedUnfairLock` / `NSLock` / actor；纯值模型 `Sendable` + `Hashable`（`TamioNative` 模型）。
- `Task` 结构化取消；`LatencyMonitorCenter` 等长任务用 **UUID token** 防止 stop → start 竞态。
- 桥接 ObjC（`NSRemoteShell` / Ghostty）处有 `@unchecked Sendable` 过渡；Live Activity 的 `Activity.update/end` 调用沿用既有 `nonisolated(unsafe) let target` 模式。
- `MonitorSession.withShell` 有单一总预算，`opsWithShell` 不再外层重试。

## 6. 安全

- 所有远程命令：参数白名单 + `ShellQuote.single` 转义（`CommandRiskClassifier` 做风险分级）。
- 不自动配置免密 sudo；提权按需、会话级显式确认。
- 凭据：Keychain（`TailscaleTokenStore` / `Keychain`），不进日志不同步；`CommandHistoryStore` 仅内存 + `SecretPromptGate`。
- 防火墙防锁死：修改前核对当前 SSH 端口与 `$SSH_CONNECTION`；快照 + `setsid` 后台 60 s 自动回滚（不依赖当前 SSH 通道）。
- Widget 快照脱敏：只有 name、host:port、在线状态、占用百分比。
- 通知 / 活动内容不含凭据；`TamioDeepLink` 只含 UUID。

## 7. 存储

| 数据 | 位置 |
|---|---|
| 主机、片段、设置等 | `TamioStore`（既有） |
| 监控历史 | `MonitorHistoryStore` JSON（240 点 / 7 天） |
| 阈值 | `MonitorThresholdStore`（UserDefaults，按服务器） |
| 远端收藏夹 / 搜索历史 | `RemoteFavoritesStore`（按服务器，本机） |
| 网络地址选择 | `AddressSelectionStore`（内存，300 s） |
| Tailscale token | Keychain（`kSecClassGenericPassword`，`AfterFirstUnlockThisDeviceOnly`） |
| Widget 快照 | App Group `group.sb.moe.tamio` / `tamio.widget.snapshot.v1` |
| 上传续传账本 | 远端 `.tamio-part`（既有机制扩展） |

## 8. 构建与验证

- 本地：`XCODE_XCCONFIG_FILE=/tmp/noicon.xcconfig ios-build Application/TamioMobile`（Linux 上的 xcodebuild + xcodegen 封装），每满 3 次清 `Application/TamioMobile/build/x86sim`。
- 云端（只在 `swift-tests` 等本地跑不了的时候）：`.github/workflows/ios.yml` 的 `swift-tests`（含 `Foundation/TamioNative`）与 `build-simulator`。
- `build-macos` 仅 `workflow_dispatch`；tag 的 `build-macos-release` 逻辑保留不变。
- 本地 `swift test`：`Foundation/TamioNative`（15 个用例）可直接在 Linux 跑。

## 9. 上游同步

- `upstream` = `zxfccmm4/tamio`；`origin` = `wedfkewn/tamio-app`。
- `.github/workflows/upstream-sync-check.yml`：只检测上游变化、生成对照 / 冲突报告，不开 PR 自动覆盖 `main`。
- `docs/upstream-sync.md` + `docs/custom-features.md`：合并上游时逐项核对自定义功能。

# 第六阶段（收官）：Apple 原生体验与五大入口收口 — 实施计划与交付记录

基线 `main` @ `3933b8f`（阶段五收口）；分支 `feat/phase6-native`。
范围：`Foundation/TamioNative`（新共享包）+ `Foundation/TamioModule`（少量接线）+ `Application/TamioMobile`（含 `TamioMobileWidgets` 扩展）。
`Application/Tamio`（macOS）本阶段零改动；`build-macos` 仍仅 `workflow_dispatch`。

图例：✅ 已交付并有单测；🟡 部分交付；❌ 未做（含评估）。

## 0. 阶段五审查 P2 修复

| 项 | 实现 | 文件 | 测试 |
|---|---|---|---|
| P2-1 延迟监控 stop → start 竞态 | `LatencyMonitorCenter` 为每次 `start` 生成 `UUID` token（`tokens[machineID]`）；任务收尾只在自己仍是当前 token 时清理 `tasks` / `running`（`taskDidEnd(machineID:token:)`） | `Networking/LatencyMonitorCenter.swift` | `Phase6NativeTests.testStaleLatencyTaskDoesNotClearNewRun` |
| P2-2 离开页面停止轮询 | `NetworkToolsView` `.onDisappear { latencyCenter.stop(machineID: machineID) }` | `Interface/ServerTools/NetworkToolsView.swift` | 编译 + 与 footer 文案一致 |
| P2-3 诊断四步同一目标地址 | `SSHConnectionDiagnostics.run` 的 DNS / TCP / HostKey / 登录全部使用 `MachineEndpointResolver.dialTarget(for:)`；`SSHDiagnosticReport.target` 记录并在报告首行显示 `Target: host:port`（IPv6 加括号） | `Networking/SSHConnectionDiagnostics.swift`、`NetworkToolsView.swift` | `Phase5NetworkTests`（target 字段）+ `Phase6NativeTests.testTargetDescriptionBracketsIPv6` |
| P2-4 本地网络用途说明 | `project.yml` 增加 `INFOPLIST_KEY_NSLocalNetworkUsageDescription`，重新生成 `TamioMobile.xcodeproj` | `Application/TamioMobile/project.yml` | 构建后 Info.plist 验证 |
| 其它 | 延迟监控 target 参数校验（空 host / 端口 0 / 70000 拒绝启动） | 同上 | `Phase6NativeTests.testLatencyMonitorRejectsInvalidTargets` |

## 1. WidgetKit（桌面与锁屏小组件）

| 项 | 实现 | 文件 |
|---|---|---|
| 快照模型（纯逻辑） | `TamioWidgetSnapshot` / `TamioWidgetServer`（id、name、address、isOnline、cpu/memory/disk 百分比、lastUpdated）、`onlineCount`、`orderedServers`、`recentServers`、`TamioWidgetSnapshotCodec` | `Foundation/TamioNative/Sources/TamioNative/TamioWidgetSnapshot.swift` |
| App Group 共享 | `TamioWidgetSnapshotStore`：App Group `group.sb.moe.tamio`，key `tamio.widget.snapshot.v1`；`TamioMobile.entitlements` / `TamioMobile-Debug.entitlements` / `TamioMobileWidgets.entitlements` 增加 `com.apple.security.application-groups` | 同文件 + 两个 entitlements + `project.yml` |
| 快照发布 | `WidgetSnapshotPublisher`（@MainActor）：启动立即发布，此后每 15 s 以及回前台时调用 `makeSnapshot()`；内容变化才写 App Group 并 `WidgetCenter.shared.reloadTimelines(ofKind:)`；只含 name、host:port、在线状态、三项占用，**不含用户名 / 凭据 / 路径** | `Application/TamioMobile/TamioMobile/Application/WidgetSnapshotPublisher.swift` |
| 小组件 | `TamioServerStatusWidget`（kind `TamioServerStatusWidget`，`.systemSmall` / `.systemMedium` / `.accessoryRectangular`）：在线状态、CPU / 内存 / 磁盘占用、最近服务器；点击 `widgetURL` → `tamio://server/<id>/detail`；无数据时显示空态；gallery 有占位样张 | `Application/TamioMobile/TamioMobileWidgets/TamioServerStatusWidget.swift` |
| 注册 | `TamioMobileWidgets` bundle 加入 `TamioServerStatusWidget` 与 3 个新 Live Activity | `TamioMobileWidgets/TamioMobileWidgets.swift` |

## 2. ActivityKit（灵动岛与实时活动）

| 项 | 实现 | 文件 |
|---|---|---|
| 传输进度 | `TamioTransferAttributes`（`TransferActivityProgress`：hostName、title、currentFile、completedFiles/totalFiles、bytesDone/totalBytes、phase）；`TransferLiveActivityCenter` 每秒读 `TransferQueue.shared.jobs`，有活动任务才请求 / 更新，全部结束按 failed / completed 收尾；后台不新建 Activity | `SharedActivity/TamioTransferAttributes.swift`、`Application/NativeActivityCenters.swift` |
| 批量命令 | `TamioBatchAttributes`（`BatchActivityProgress`：title、detail、completed、total、failed）；`BatchLiveActivityCenter.begin/update/finish`，由 `SnippetExecuteContext` 在批量执行开始 / 每个主机完成 / 结束时调用 | `SharedActivity/TamioBatchAttributes.swift`、`Interface/Snippet/SnippetExecuteContext.swift` |
| 持续运维任务 | `TamioOpsAttributes`（`OpsActivityProgress`：title、detail、step、steps，`fraction` 可空）；`OpsLiveActivityCenter.begin → UUID token`、`update(token:…)`、`finish(token:phase:)`；接入 `FirewallView` 60 秒回滚倒计时（每秒 `Rollback in %llds`，到期 / 保留即收尾）与 `PackagesView` 操作（`Package operation`） | `SharedActivity/TamioOpsAttributes.swift`、`Interface/ServerTools/FirewallView.swift`、`PackagesView.swift` |
| 状态映射（纯逻辑） | `NativeActivityPhase`、`TransferActivityProgress` / `BatchActivityProgress` / `OpsActivityProgress` 的 fraction / percent / remaining / phase 计算，全部 `Hashable` 供 SwiftUI 比较 | `Foundation/TamioNative/Sources/TamioNative/NativeActivityModels.swift` |
| 展示 | `TamioTransferLiveActivity` / `TamioBatchLiveActivity` / `TamioOpsLiveActivity`：锁屏 + 灵动岛展开 / 紧凑 / 最小 | `TamioMobileWidgets/TamioActivityWidgets.swift` |

遵守 iOS 后台限制：不使用音频 / 定位等保活；Activity 只在 App 前台由真实状态启动，更新只跟随真实进度。

## 3. App Intents（Siri 与快捷指令）

| 意图 | 行为 | 文件 |
|---|---|---|
| `RunFavoriteSnippetIntent` | 选择 `SnippetAppEntity`（`SnippetEntityQuery`，置顶优先）与服务器，经 `runOneShotSSH` 执行片段并返回输出 | `Application/TamioShortcuts.swift` |
| `GetServerStatusIntent` | 读 `LiveStatusCenter` 当前会话的实时状态，返回 `Host / CPU / Memory / Disk / Load average` 文本；无数据如实说明 | 同上 |
| `OpenRemoteDirectoryIntent` | 校验路径（必须以 `/` 开头、无换行 / NUL）后 `ServerActions.openFiles(id, initialPath:)` 打开 SFTP 到该目录 | 同上 + `Interface/Machine/ServersView.swift` |
| App Shortcuts | `TamioAppShortcutsProvider` 追加上述 3 个 `AppShortcut`（含 `\(.applicationName)` 短语） | 同上 |
| Deep Link 路由 | `TamioDeepLink` 解析 / 构造：`tamio://server/<id>/detail|terminal|files?path=…`、`tamio://session/<id>`、`tamio://assistant/<id>`；`TamioMobileApp.handleIncomingURL` 新接 server detail（`ServerActions.openDetail`）与 files（`ServerActions.openFiles`），其余沿用既有处理；`openDetail` 以 sheet 展示 `ServerDetailView(machineID:)` | 同文件 + `TamioMobileApp.swift` |
| 文件起始路径 | `FileTransferContext.initialRemotePath` + `FileTransferManager.begin(for:force:initialPath:)`，`FileTransferView.onAppear` 消费一次后清空 | `FileTransferContext.swift`、`FileTransferManager.swift`、`FileTransferView.swift` |

## 4. 其它原生能力与评估

| 项 | 实现 | 文件 |
|---|---|---|
| Spotlight 主机搜索 | `SpotlightHostRecord`（identifier 前缀 `sb.moe.tamio.host.`、title / description / keywords、跳过无名或空地址；`hostID(fromUniqueIdentifier:)`）；`HostSpotlightIndexer` 监听 `TamioStore.$machineGroup`（500 ms 防抖）批量 `CSSearchableIndex.default().indexSearchableItems`，删除消失的 id；`TamioMobileApp.onContinueUserActivity(CSSearchableItemActionType)` → `ServerActions.openDetail(id)` | `SpotlightHostRecord.swift`、`HostSpotlightIndexer.swift`、`TamioMobileApp.swift` |
| iPad 多窗口 | `INFOPLIST_KEY_UIApplicationSupportsMultipleScenes: YES`（生成 manifest 已验证 `UIApplicationSupportsMultipleScenes = true`，`UIApplicationSceneManifest_Generation = YES`）；App 为 SwiftUI `WindowGroup` 生命周期，iPadOS 可直接开多个窗口 | `project.yml`（已含）、构建产物 Info.plist 核对 |
| 系统本地通知 | `NativeNotificationCenter`（`UNUserNotificationCenter`）：(1) `TransferQueue.onJobEnded` → 仅 App 不在前台时通知 Download finished / Upload finished / Transfer failed；(2) 每 10 s 读 `LiveStatusCenter.shared.sessions` + `MonitorThresholdStore.load(for:)` + `MonitorAlertEvaluator.evaluate` → `Threshold alert · <服务器>`，同一告警持续期间只提醒一次；首次使用请求 `.alert/.sound/.badge` 授权 | `NativeNotificationCenter.swift`、`TransferQueue.swift`（`onJobEnded` 回调） |
| Handoff 评估 | 结论：**本期不接入**（无 macOS 对端、不新增 macOS 投入；iPhone↔iPad 场景收益有限且需 NSUserActivityTypes 等改动）。完整评估见 [`phase-6-handoff-eval.md`](phase-6-handoff-eval.md) | 文档 |
| 五大入口核对 | 主机 / 终端 / 文件 / 工具 / 设置 入口与 iPhone / iPad 自适应布局核对结果见 [`feature-matrix.md`](feature-matrix.md)、[`known-limitations.md`](known-limitations.md) | 文档 |

## 5. 终版文档

- [`phase-6-plan.md`](phase-6-plan.md)（本文件）
- [`phase-6-handoff-eval.md`](phase-6-handoff-eval.md)
- [`feature-matrix.md`](feature-matrix.md)：终版四分类对照表（六阶段交付后）
- [`architecture.md`](architecture.md)：架构说明
- [`known-limitations.md`](known-limitations.md)：已知限制 + 真机必测清单
- [`docs/custom-features.md`](../custom-features.md)：追加第六阶段
- `CHANGELOG.md` `[Unreleased]`

## 本地化

- `Application/TamioMobile/TamioMobile/Resources/Localizable.xcstrings`：新增 18 条 × 5 语种（en / zh-Hans / zh-Hant / ja / ko）——阶段六主体 15 条 + 阶段五 P2 的 2 条（Target 行等）+ 复审补的 1 条（invalidPath 报错）。
- `Application/TamioMobile/TamioMobileWidgets/Localizable.xcstrings`：新增 23 条 × 5 语种（小组件与三个 Live Activity 文案）。
- 只改 iOS 目录，未改 macOS `Localizable.xcstrings`。

## 测试

- 新包 `Foundation/TamioNative/Tests/TamioNativeTests/TamioNativeTests.swift`：15 个用例 —— Deep Link 各路由往返 / URL 形状 / files path / 拒绝畸形、快照 Codec 往返 / 脱敏 / 排序与最近服务器 / 存储读写、App Group 标识稳定、Spotlight identifier 往返 / 描述关键词 / 跳过占位、Live Activity 进度分数与 phase 映射。
- `Foundation/TamioModule/Tests/TamioModuleTests/Phase6NativeTests.swift`：3 个用例（延迟监控 token 竞态、目标校验、`targetDescription` 的 IPv6 方括号 / 去空格）+ `Phase5NetworkTests` 补 `target` 断言。
- CI `swift-tests` 循环新增 `Foundation/TamioNative`。
- 本地 `ios-build Application/TamioMobile`（`XCODE_XCCONFIG_FILE=/tmp/noicon.xcconfig`）：`** BUILD SUCCEEDED **`（含 `TamioMobileWidgets.appex` 嵌入）。
- 每 3 次本地 `ios-build` 清一次 `Application/TamioMobile/build/x86sim`。

## 已知限制（详见 known-limitations.md）

- 小组件只读 App Group 快照，不会自己连服务器；快照在 App 存活期间每 15 s 更新。
- Live Activity 只能在 App 前台创建/启动；App 被挂起后不会继续刷新。
- 阈值告警轮询只在 App 运行时进行（iOS 不允许常驻轮询）。
- Spotlight 索引在本机；删除记录依赖 `indexed` 集合（App 重启后的删除由 Spotlight 自身的 domain 替换兜底）。
- Handoff 不接入；FileProvider 扩展未做（第四阶段评估）。

## 复审 P2 修复（合入 main 前）

| 项 | 修复 | 文件 |
|---|---|---|
| 小组件空刷 | `WidgetSnapshotPublisher.sameContent` 比较 widget 实际展示字段（id / name / address / online / 三项占用）与 recentServerIDs，忽略 `generatedAt` 与 `lastUpdated`；无变化不写 App Group、不 reload 时间线 | `WidgetSnapshotPublisher.swift` |
| Live Activity 空推 | `TransferLiveActivityCenter.apply` 改为比较 `progress` 而非含 `updatedAt` 的整个 `ContentState`，进度不变不调用 `update` | `NativeActivityCenters.swift` |
| 通知授权时机 | `NativeNotificationCenter.start()` 启动时请求一次 `.alert/.sound/.badge`（未决定时），`post()` 保留未授权兜底 | `NativeNotificationCenter.swift` |
| 测试对齐 | `Phase6NativeTests` 新增 `targetDescription` 的 IPv6 方括号 / 已带方括号 / 去空格 3 条断言 | `Phase6NativeTests.swift` |
| iPad 多窗口说明 | `known-limitations.md` 写明多窗口共享全局导航与弹窗状态（单例 `TamioStore` / `ServerActions` / 各 Manager），并加入真机必测项 | `known-limitations.md` |
| 漏翻键 | `Enter an absolute path that starts with /.` 补进 iOS 5 语种 | `Localizable.xcstrings` |

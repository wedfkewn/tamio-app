# Handoff 跨设备接续能力评估（阶段六）

结论：**本期不接入 Handoff**。理由与后续可行路径如下。

## 1. Handoff 需要什么

Apple 的 Handoff（`NSUserActivity`）要成立，至少需要：

1. 发起端创建一个 `NSUserActivity`，设置 `activityType`（必须在 Info.plist 的 `NSUserActivityTypes` 里声明）
   与 `isEligibleForHandoff = true`，并可带 `userInfo` / `targetContentIdentifier`。
2. 同一 Apple ID 登录的另一台设备上，有**同一开发者、同一 Bundle ID** 的 App（或明确声明 `NSUserActivityTypes`
   的对端 App）实现 `application(_:continue:restorationHandler:)` 或 SwiftUI 的 `.onContinueUserActivity`。
3. 蓝牙 / Wi‑Fi 等近场通道可用（系统负责，无需 App 处理）。
4. App 在前台把 `userActivity` 设为当前活动，并可在 `NSUserActivityDelegate` 里刷新 `userInfo`。

## 2. 当前工程现状

| 项 | 现状 |
|---|---|
| iOS App | `sb.moe.tamio`（`Application/TamioMobile`），SwiftUI `WindowGroup` 生命周期，`TamioMobileApp` 已实现 `.onContinueUserActivity(CSSearchableItemActionType)`（Spotlight 跳转）与 URL deep link 处理 |
| macOS App | `Application/Tamio`（独立工程与 Bundle），按 2026‑12‑18 的决策**不再新增 macOS 投入**，仅保持原代码可编译 |
| 已有 `NSUserActivity` | 无 `NSUserActivityTypes` 声明；未创建任何 `NSUserActivity` |
| 跨设备身份 | 已用 iCloud 同步（`CloudSync` + `SyncCipher`），但同步不等同于 Handoff |
| App Intents | 已有 `OpenServerTerminalIntent`、`RunSSHCommandIntent`、`GetServerStatusIntent`、`OpenRemoteDirectoryIntent` 等，可通过「快捷指令」跨设备使用，但这是快捷指令，不是 Handoff |

## 3. 为什么本期不做

- **没有对端**：Handoff 的核心价值是「手机上看了一半，换 Mac 继续」。本项目已明确停止 macOS 端功能投入，
  而 macOS 端是另一个 Bundle 与工程，不会自动成为 Handoff 对端。
- **iPhone ↔ iPad 的剩余价值有限**：两端都是同一个 App，且 iCloud 同步已让主机、收藏、设置一致，
  「打开同一台服务器」用 Spotlight / 小组件 / App Intents 的 deep link 已能一步到达。
- **要新增的声明与状态**：`NSUserActivityTypes`、`NSUserActivity` 的创建 / 失效时机、`userInfo` 里不能放凭据
  （只能放服务器 UUID），需要额外的生命周期与隐私检查；收益不足以抵消复杂度。
- **会引入用户预期但无法兑现的承诺**：如果只在 iOS 内部做 Handoff，用户在 Mac 上什么也接不到，体验是断裂的。

## 4. 如果将来要做：最小可行设计

（本轮只记录，不实现。）

1. Information Property List 增加 `NSUserActivityTypes = ["sb.moe.tamio.viewServer"]`。
2. 打开 `ServerDetailView` 时：
   ```swift
   let activity = NSUserActivity(activityType: "sb.moe.tamio.viewServer")
   activity.title = machine.name
   activity.isEligibleForHandoff = true
   activity.userInfo = ["serverID": machine.id.uuidString]   // 只放 UUID，不放地址/凭据
   activity.becomeCurrent()
   ```
   离开页面时 `resignCurrent()`。
3. 在 `TamioMobileApp` 增加 `.onContinueUserActivity("sb.moe.tamio.viewServer")`：
   从 `userInfo["serverID"]` 解析 UUID → `ServerActions.openDetail(id)`（与 Spotlight 的路径相同）。
4. macOS 端若要成为对端：同一 `activityType` 的 `NSUserActivity` + `NSUserActivityTypes`（另一个 Bundle 也需
   在 Team 下声明相同 activityType 才能被系统配对）→ 打开同一服务器。
5. 隐私：`userInfo` 只放 UUID；不能在 `title` 里放内网地址等敏感信息（会显示在锁屏的 Handoff 提示上）。
6. 备案测试：同一 Apple ID 的两台真机靠近、锁屏 Handoff 图标、Mac 未安装时的静默不出现。

## 5. 结论

- **0 行代码引入**，文档记录评估。
- 当「重启 macOS 端投入」或「明确需要 iPhone ↔ iPad Handoff」时，按第 4 节最小设计实现即可（约 1 个文件 + plist 声明）。

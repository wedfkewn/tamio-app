# 第五阶段：网络与 Tailscale — 实施计划与交付记录

基线 `main` @ `adcff70`（阶段四收口）；分支 `feat/phase5-network`。
范围：`Foundation/TamioModule`（共享层）+ `Application/TamioMobile`（iOS / iPadOS 界面）。
`Application/Tamio`（macOS）本阶段无任何改动。

图例：✅ 已交付并有单测；🟡 部分交付；❌ 未做（含评估）。

## 原则

- 只做真实能力：DNS / TCP / 延迟都来自 `getaddrinfo` / `connect`，显示什么就是什么；
  查不到就显示失败原因，不伪造数据。
- Tailscale：只读取授权 API 的设备列表（Bearer token，存 Keychain，仅本机），
  不修改 ACL、不绕过 Tailscale 自身认证、不实现 VPN 客户端。
- iOS 沙盒不能发 ICMP：Ping / Traceroute 在服务器上（经当前 SSH 会话）执行，
  目标先经 `NetworkProbeCommands.isValidTarget` 校验，再 `ShellQuote.single` 转义。
- 不新增 AI；不复制 ServerBox（AGPL）代码；只改 iOS / iPadOS + Foundation。

## 交付表

| 需求 | 实现 | 文件 | 测试 |
|---|---|---|---|
| Tailscale IP / MagicDNS 校验 | `IPv4Address`（严格 dotted-quad）、`TailscaleAddress`（100.64.0.0/10、`*.ts.net`）、`HostnameRules` | `Networking/NetworkAddressRules.swift` | `Phase5NetworkTests.testTailscaleIPv4Range` / `testMagicDNSNames` / `testHostnameAndIPv4Rules` |
| 授权 API 设备列表 | `TailscaleAPIClient`（GET `/api/v2/tailnet/-/devices`，Bearer，401/403/HTTP 映射）、`TailscaleDeviceParser`、`TailscaleHTTPTransport` 可注入 | `Networking/TailscaleAPIClient.swift`、`TailscaleModels.swift` | `testTailscaleAPIClientURLHeadersAndParsing`、`testTailscaleAPIClientStatusMapping`、`testTailscaleDeviceParser` |
| Token 存 Keychain | `TailscaleTokenStore`（`kSecClassGenericPassword`，`AfterFirstUnlockThisDeviceOnly`，不写日志/同步） | `Networking/TailscaleTokenStore.swift` | 编译期；Keychain 不在单测触碰 |
| 一键导入为 SSH 主机 | `TailscaleImporter.machine(from:)`：Tailscale IP 主地址 + MagicDNS 备用地址 + `tailscale.deviceId` 去重；`TailscaleView` 设备列表（在线状态 / OS / 用户）与 Import / Import all | `Networking/TailscaleModels.swift`、`Interface/ServerTools/TailscaleView.swift` | `testTailscaleImporterBuildsAMachineWithMagicDNSAlternate` |
| 多地址配置（公网 / 局域网 / Tailscale） | `MachineEndpoint` + `RDMachine.alternateEndpoints`（`attachment["network.endpoints"]` JSON，随同步走）；`endpointCandidates()` 主地址在前并去重 | `Networking/MachineEndpoint.swift`、`Interface/Machine/EditMachineView.swift`（Other Addresses 编辑区） | `testEndpointsRoundTripThroughAttachmentAndCandidates`、`testPrimaryEndpointKindInfersTailscaleAndPublic` |
| 自动选择可用地址 | `AddressAutoSelector.select` 并发 TCP 探测（`TCPLatencyProbe`）取最快；`AddressSelectionStore`（300 s 有效，线程安全）；`MachineEndpointResolver.dialTarget` 被 `NSRemoteShell.configured(for:)` / `applyConnection(for:)` 使用；iOS 终端打开多地址主机前自动探测，Network Tools 里也有按钮 | `Networking/AddressSelection.swift`、`Utils/NSRemoteShell+Tamio.swift`、`Interface/Terminal/TerminalManager.swift`、`NetworkToolsView.swift` | `testAutoSelectorPicksAReachableCandidate`、`testAddressSelectionStoreExpiresAndResolverUsesThePick`、`testResolverDialsTheSelectedAlternateOnlyWhileItIsConfigured` |
| DNS 查询 | `DNSLookup.lookup`（getaddrinfo，A/AAAA/规范名） | `Networking/DNSLookup.swift` | `testDNSLookupResolvesLocalhostAndRejectsEmpty` |
| TCP 端口连通性测试 | `PortConnectivity.check` / `parsePort`（1…65535） | `Networking/PortConnectivity.swift` | `testPortConnectivityOutcomes` |
| 网络延迟监控 | `LatencyMonitorCenter`（@MainActor，3 s 循环，写 `ConnectionLatencyStore`，`ConnectionLatencyStore` 原有 20 样本历史复用）；UI 用 Swift Charts 画线 | `Networking/LatencyMonitorCenter.swift`、`NetworkToolsView.swift` | 现有 `ConnectionLatencyTests` + 编译 |
| SSH 连接诊断 | `SSHConnectionDiagnostics.run`：DNS → TCP → Host key（`KnownHosts.savedKey/refusedKey`）→ 真实 `connectAndAuthenticate`；失败用 `SSHErrorClassifier.diagnose` 给原因与建议 | `Networking/SSHConnectionDiagnostics.swift` | `testDiagnosticReportShape` + 现有 `SSHErrorClassifierTests` |
| 本地网络信息 | `LocalNetworkInfo.snapshot`（getifaddrs 接口地址、hostname）+ `NetworkPathWatcher.isSatisfied` | `Networking/LocalNetworkInfo.swift` | `testLocalNetworkSnapshotHasInterfaces` |
| 远程网络信息 | `RemoteNetworkInfoReader.command`（`ip -o addr show` 或 `ifconfig -a`，`ip route` 或 `netstat -rn`）+ `parse` | `Networking/RemoteNetworkInfo.swift` | `testRemoteNetworkInfoParsesIPAddrOutput`、`testRemoteNetworkInfoParsesIfconfigOutput` |
| Ping / Traceroute | `NetworkProbeCommands.ping/traceroute`：目标校验 + 引号；经 `opsWithShell` 在服务器上执行；沙盒无 ICMP 的说明写在 UI footer | `Networking/NetworkProbeCommands.swift`、`NetworkToolsView.swift` | `testProbeCommandsValidateAndQuote` |
| Mosh 评估 | 见 [`phase-5-mosh-eval.md`](phase-5-mosh-eval.md)：**不引入**（GPLv3、C++ 依赖、iOS 后台挂起、UDP 与 Ghostty 集成均不满足） | 文档 | — |
| 阶段四 P2 修复 | 预览解码挪 `.task` + `@State`（图片 / Markdown / AVPlayer）；预览与分享的临时目录清理 `cleanupPreview`；续传进度从 offset 起步（`UploadResume.resumedProgress`） | `RemoteFilePreviewView.swift`、`FileTransferContext+Preview.swift`、`RemoteFileToolsView.swift`、`TransferQueue.swift`、`UploadResume.swift` | `testResumedUploadProgressStartsAtOffsetAndReachesTotal` |

## 复用的既有能力

- `TCPLatencyProbe`（TCP RTT）不再重造；`ConnectionLatencyStore` 的 20 条/服务器历史直接复用。
- `SSHErrorClassifier` 的分类、摘要与建议直接复用于诊断结果。
- `KnownHosts.savedKey / refusedKey` 判断主机密钥状态。
- `NetworkPathWatcher` 的 path 状态用于本地网络区。
- `MonitorSession.withShell` + `OpsRun.run` 用于远程命令（网络信息、ping、traceroute）。
- `TamioStore.workerAssociatedIdentity / workerIdentitiesForAutoAuth` 用于诊断的真实登录尝试。

## iOS / iPadOS 界面

- `ServerToolsView` 新增 **Network** 区：`Network Tools`（`NetworkToolsView`）与 `Tailscale`（`TailscaleView`）。
- 服务器菜单（`ServerMenuItems`）新增 `Network Tools…` 快捷入口（`ServerActions.openNetworkTools`）。
- `EditMachineView` 新增 **Other Addresses**：每行 Kind（Public / LAN / Tailscale）+ Host + 可选 Port，可删可加；
  非法 host / port 会禁止保存并标红。
- `NetworkToolsView`：地址列表 + 自动选择、DNS 查询、TCP 端口测试、延迟监控（Chart）、SSH 连接诊断四步、远程接口/路由、本机网络、远程 Ping/Traceroute。
- 三态：错误 / 空 / 未知都有具体文案；远程功能在无 `MonitorSession` 时说明需要开启 Live Server Status。

## 本地化

`Application/TamioMobile/TamioMobile/Resources/Localizable.xcstrings` 新增约 96 条键 × 5 语种（en / zh-Hans / zh-Hant / ja / ko）。
（macOS 的 `Localizable.xcstrings` 本阶段不改。）

## 已知限制

- `getaddrinfo` 的 DNS 查询使用系统解析器，不支持指定 DNS 服务器或任意记录类型（MX/TXT 等）。
- TCP 端口测试只区分「连上」与「没有应答」，无法从沙盒区分 refused 与 filtered。
- 自动选择只在打开终端（多地址时）与手动按钮触发；每个选择 300 s 内有效。
- 远程网络信息依赖服务器有 `ip` 或 `ifconfig` / `netstat`；都没有时显示服务器原始输出/空。
- 远程 Ping / Traceroute 依赖服务器安装 `ping` / `traceroute`，缺失时如实显示其 stderr。
- Tailscale API 只做设备列表读取（devices:read）；不管理 ACL、密钥过期或 subnet router。

## 测试

新增 `Foundation/TamioModule/Tests/TamioModuleTests/Phase5NetworkTests.swift`（19 个用例）：
IPv4 / Tailscale / MagicDNS / hostname 规则、端点持久化与候选、主地址类型推断、选择存储过期与
resolver 生效条件、自动选择（本地监听端口）、Tailscale 解析 / 导入 / API 客户端 mock、
DNS（localhost）、端口测试、probe 命令校验与引号、远程网络信息两种输出、本机接口、诊断报告形状。

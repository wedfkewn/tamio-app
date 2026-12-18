# 第三阶段：服务器监控增强 — 实施计划与交付记录

基线 `main` @ `7900d6d`（阶段二收口）；分支 `feat/phase3-monitor`。
范围：`Foundation/MachineStatus`（采集与解析）、`Foundation/MachineStatusView`（历史、采样节奏、告警模型）、
`Application/TamioMobile`（iOS / iPadOS 界面与 Swift Charts）。`Application/Tamio`（macOS）本阶段零改动。

图例：✅ 已交付并有单测；🟡 部分交付；❌ 未做。

## 原则

- 全部通过既有 SSH 通道（`NSRemoteShell.beginExecute`）采集，不要求服务器安装额外服务。
- **缺失就显示未知 / 不支持**：`ServerStatus.extended == nil` 表示「尚未问过」；`sensors == []` 表示「问过，服务器没有」。
  任何读不到的值都不会写成 0。
- 采集命令合并（一次 exec channel 读完整组），慢读数与快读数分开：基础采样保持 `TamioStore.monitorInterval`，
  扩展读数与 SMART 各有自己的时钟（见 WP2）。
- 解析全部是纯函数，输入是服务器原样输出，配 fixture 单测。

## WP1 监控指标补缺

| 指标 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| CPU 温度 | `extendedScript` 读 `/sys/class/thermal/thermal_zone*`（`type` + `temp` 毫度）与 `/sys/class/hwmon/hwmon*/temp*_input`；`parseThermalZones` / `parseHwmon` → `[TemperatureSensor]`（id、名称、摄氏度，非法值跳过）；`primaryCPUTemperature` 按 `x86_pkg_temp` → `coretemp` → `k10temp` → `cpu_thermal` → `soc_thermal` → `cpu` → `package` 的优先级选 CPU 主温度 | `MachineStatus/SSI+ExtendedMetrics.swift` | `ExtendedMetricsTests`（`testThermalZonesBecomeSensors`、`testHwmonSensorsReadTheirChipAndLabel`、`testPrimaryCPUTemperaturePrefersThePackageSensor`） | ✅ |
| CPU 频率 | `/sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq`（kHz，多核取平均）+ `cpu0/cpufreq/cpuinfo_max_freq`；没有 cpufreq 时退回 `/proc/cpuinfo` 的 `cpu MHz` 行 | 同上（`parseCPUFrequency`） | `testFrequencyFromCpufreqIsAveragedAcrossCPUs`、`testFrequencyFallsBackToProcCpuinfo` | ✅ |
| GPU 温度 | `nvidia-smi --query-gpu=…,temperature.gpu` 增加第 11 列 → `SingleGraphicsInfo.temperature: Float?`（`[N/A]` → nil，旧 10 列夹具仍可解析）；另读 `/sys/class/drm/card*/device/hwmon/hwmon*/temp1_input`（AMD / 开源驱动）取最大有效值 → `ExtendedMetrics.gpuTemperatureCelsius` | `SSI+GraphicsInfo.swift`、`ServerStatusInfo.swift`、`SSI+ExtendedMetrics.swift` | `testNvidiaSmiTemperatureColumnIsOptional`、`testDRMTemperaturesTakeTheWarmestValidReading` | ✅ |
| 在线用户 | `who` 输出逐行解析：用户名、TTY、来源主机（括号内，可为空）、登录时间 → `[OnlineUser]` | `ExtendedMetricsParser.parseWho` | `testWhoParsesNameTerminalHostAndTime` | ✅ |
| 磁盘 SMART 健康 | 独立低频探针 `smartScript`：`command -v smartctl` 缺失 → `smart-missing`；`smartctl --scan` 找盘后对每块盘 `smartctl -H`，解析 `SMART overall-health self-assessment test result: PASSED / FAILED`；权限不足 → `noPermission`；认不出 → `unknown`。`SmartHealth = unknown / missing / noPermission / answered([SmartDisk])` | `SSI+ExtendedMetrics.swift`（`smartScript`、`parseSmartHealth`） | `testSmartHealthDistinguishesAnswers` | ✅ |
| 系统版本与硬件信息 | `uname -rm`（内核 release + 架构）、`/proc/cpuinfo` 的 `model name` / `Hardware` / `Processor`（CPU 型号）、`/sys/class/dmi/id/{sys_vendor,product_name,board_name}`（厂商 / 产品 / 主板）→ `HardwareInfo`（全字段可选） | `parseUname`、`parseCPUModel`、`parseDMI`、`assemble` | `testUnameCpuinfoAndDMIBecomeHardwareInfo`、`testAssembleCombinesEverySection` | ✅ |
| 合并采集 | `extendedScript` 一个命令、8 个 `<<<TAMIO-SECTION:…>>>` 段（uname / cpuinfo / dmi / thermal / hwmon / cpufreq / who / gputemp），沿用既有 `ProcParsers.splitMonitorSections`；`requestExtendedInfo` 解析后一次性 `objectWillChange.send()` + 赋值 | `SSI+ExtendedMetrics.swift` | `testExtendedScriptCarriesEverySectionMarker`、`testAssembleOnAHostThatAnswersNothing` | ✅ |

## WP2 监控机制增强

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 快慢分离 + 独立采样频率 | `MonitorCadence`：扩展读数默认 30 s（5…3600 可调）、SMART 默认 300 s（30…86400 可调），存 `UserDefaults`（`sb.moe.tamio.monitor.extendedInterval` / `…smartInterval`），越界自动夹紧；`MonitorSession.refreshSlowInfo` 在每轮主采样成功后按各自 `isDue(last:now:interval:)` 检查是否到期，`requestExtendedInfo` / `requestSmartInfo` 走同一个 warm shell 的 `workQueue`；重连（`opened`）时清零计时重新探测 | `MachineStatusView/MonitorCadence.swift`、`MonitorSession.swift` | `testCadenceClampsAndSpacing` | ✅ |
| 前后台动态调频 | 只有 `scope == .full` 且非 background 的轮次才会跑慢探针（后台 summary 只维持卡片，不读温度、更不唤醒 SMART）；主采样频率沿用既有 `LiveStatusCenter` / `BackgroundMonitorSlots` 的前后台节流 | `MonitorSession.refreshSlowInfo` | 随 `BackgroundMonitorSlotsTests` 既有行为 | ✅ |
| 本地历史持久化 | `MonitorHistory` 改为 `Codable, Sendable`，容量 60 → **240 点**，新增 `retention = 7 天` 与 `prune(olderThan:capacity:)` / `normalize()`；新增 `MonitorHistoryStore`（`Application Support/Tamio/MonitorHistory/<uuid>.json`，使用 `JSONEncoder`/`JSONDecoder` 默认日期编码（`.deferredToDate`），`Date` 精度不丢失，**写入整体在 utility 队列**，`flush()` 供测试/挂起前等待）；`MonitorSession` 启动时 `load(for:)`、每次 `record` 后 `save`；旧版本文件缺新字段用 `decodeIfPresent` 容错 | `MonitorSession.swift`、`MonitorHistoryStore.swift` | `MonitorHistoryStoreTests`（`testRecordKeepsTheTemperatureSeriesAligned`、`testHistoryIsCappedAtItsCapacity`、`testPruneDropsOldPointsAndKeepsSeriesInStep`、`testStoreRoundTripsThroughDisk`、`testStoreDropsRecordsOlderThanRetention`、`testDecodingAFileFromAnOlderBuildKeepsWhatItHas`） | ✅ |
| 历史新增系列 | 温度 / 频率 / GPU 温度三条可选曲线随每次 `record` 入史（服务器没报就记 `nil`，不记 0） | `MonitorHistory` | 同上 | ✅ |
| 阈值告警 | `MonitorThresholds`（cpuPercent / memoryPercent / diskPercent / cpuTemperatureCelsius，全可选，nil = 未启用）；`MonitorAlertEvaluator.evaluate(status:thresholds:)` 只对「读到了且超过阈值」的指标产出一条 `MonitorAlert`（温度没上报不告警）；`MonitorThresholdStore` 按服务器 UUID 存 `UserDefaults`；`MonitorThresholdCenter`（`ObservableObject`）在保存后通知页面与总览刷新 | `MachineStatusView/MonitorAlerts.swift` | `MonitorAlertTests`（`testEvaluateReturnsOneAlertPerCrossedThreshold`、`testNoAlertsBelowThresholdsOrWhenDisabled`、`testTemperatureAlertNeedsAReading`、`testThresholdStoreRoundTripsPerMachine`） | ✅ |
| 告警展示 | 监控页顶部 `MonitorAlertBanner`（红底 + 逐条「CPU 使用率 92% 超过 80% 阈值」文案）；首页多服务器总览新增 `MonitorFleetAlertsCard`（超过阈值的服务器 + 指标摘要）；阈值与采样间隔的配置界面 `MonitorAlertsView`（齿轮入口：监控页工具栏 `bell.badge`） | `TamioMobile/Interface/Monitor/MonitorAlertsView.swift`、`MonitorView.swift`、`MobileHomeOverviewDashboard.swift` | 本地 `ios-build` 编译通过；CI `build-simulator` | ✅ |
| iOS 本地通知 | 未做：目前只做页面高亮 + 总览卡片（`UNUserNotificationCenter` 需权限弹窗与后台调度，留待后续） | — | — | ❌ |
| 可选服务端持续采集方案评估 | 见下节「可选采集协议评估」，仅文档与接口建议，**不作为强制依赖**，没有引入任何服务端程序 | 本节 | — | ✅（评估） |

### 可选服务端持续采集方案评估

现状：所有指标都是 App 通过 SSH 拉取（`requestInfoAndWait` 一轮一次 exec channel）。对长期离线、想保留长时间曲线的用户，
可选加一个服务端采集器，但**绝不作为强制依赖**、不改变现有 SSH 采集路径：

- **方案 A：systemd timer + 脚本写 JSON Lines**。用户自行部署一个只读脚本（`/usr/local/lib/tamio-collect.sh`）＋ `tamio-collect.timer`
  （30 s）把一行 JSON 追加到 `/var/lib/tamio/metrics.jsonl`（自行 rotate）。App 只在用户显式启用时用一条
  `tail -n 200 …` 通过 SSH 读回来。优点：零依赖、无端口。缺点：需要用户安装。
- **方案 B：SSH 强制命令（authorized_keys command="…"）**。把采集脚本作为受限命令，App 用同一条 SSH 连接调用。
  优点：复用现有认证；需用户改 `authorized_keys`，权限模型要写清。
- **方案 C：本地 `vnstat`/`node_exporter` 兼容**。只读 `node_exporter` 的 `/metrics`（HTTP，本机或 SSH 端口转发后），
  解析 `node_cpu_seconds_total` 等指标。优点：生态成熟；缺点：要装 exporter 并暴露 HTTP，超出「不强制安装」原则，只能作为可选。
- **接口设计（不实现）**：`protocol MonitorServerCollector { func sample() -> [MonitorSample] }`，`MonitorSample` 为
  `(timestamp, cpuPercent, memoryPercent, temperature…)`；App 端把外部样本与本地 `MonitorHistory` 合并时只按时间戳排序，
  重复时间戳去重；UI 上标注「来自服务端采集」。本阶段不写代码、不下发任何安装动作。
- **结论**：本阶段不做服务端采集，保持「SSH 拉取 + 本地持久化（7 天 / 240 点）」。等用户明确需要更长时间曲线时再按方案 A 试点。

## WP3 iOS / iPadOS 监控界面

| 项 | 实现 | 文件 | 状态 |
|---|---|---|---|
| 温度 / 频率卡片 | `MonitorExtendedSections` → `TemperatureCard`：CPU 温度、CPU 频率、GPU 温度三个大数字（未知显示 `—`）；Swift Charts 画 CPU 温度（Area+Line）与频率（Line）历史；传感器列表（最多 8 条，超出提示 `+N more sensors`）；服务器没上报时显示「This server does not report a CPU temperature.」 | `TamioMobile/Interface/Monitor/MonitorExtendedSections.swift` | ✅ |
| 在线用户卡片 | `OnlineUsersCard`：`who` 解析结果逐条（用户名 / TTY·来源 / 登录时间）；`who` 报空 → 「who reported no logged-in users.」；未探测 → 「Waiting for the extended reading…」 | 同上 | ✅ |
| SMART 卡片 | `SmartHealthCard`：`unknown` / `missing`（smartctl 未安装）/ `noPermission` / `answered` 逐盘 Healthy·Failing 与 `smartctl -H` 原文 | 同上 | ✅ |
| 硬件卡片 | `HardwareCard`：CPU 型号、内核、架构、厂商、产品、主板（缺省 `—`） | 同上 | ✅ |
| 阈值告警配置 | `MonitorAlertsView`：四个阈值的开关 + 滑杆（CPU / 内存 / 磁盘 / CPU 温度）、扩展读数与 SMART 采样间隔 Stepper、说明文字；`Save` 后 `MonitorThresholdCenter.save` + `MonitorCadence.set…` + `reevaluateRefreshDelay()` | `TamioMobile/Interface/Monitor/MonitorAlertsView.swift` | ✅ |
| 监控页接入 | `MonitorView`：`factsCard` 下新增告警 banner → `MonitorDashboard` → `MonitorExtendedSections`；工具栏新增 `bell.badge` 按钮打开 `MonitorAlertsView` | `MonitorView.swift` | ✅ |
| 多服务器总览 | `MobileHomeOverviewDashboard` 追加 `MonitorFleetAlertsCard`：列出超过阈值的服务器及指标摘要 | `MobileHomeOverviewDashboard.swift`、`MonitorAlertsView.swift` | ✅ |
| 本地化 | iOS `Localizable.xcstrings` 新增 45 条 × 5 语种（en / zh-Hans / zh-Hant / ja / ko）；按新约定不再改 macOS 目录 | `TamioMobile/Resources/Localizable.xcstrings` | ✅ |

## 本阶段顺手收掉的阶段二审查 P2

- **P2-A `OpsSupport.opsWithShell` 最坏等待约 8 分钟**：`MonitorSession.withShell` 增加 `wait: TimeInterval = 20` 参数；`opsWithShell` 改为**单一总预算** `timeout = 25 s`（默认），每次调用把 `withShell` 的等待夹在「剩余时间」之内，超时即返回 nil（不再 24 × 20 s 的乘数）。
- **P2-B `nft` 真·空规则集仍报读失败**：新增 `FirewallController.parseRulesRead(kind:output:)`；`nftables` 的空输出判 `.rules([])`，ufw / firewalld 的空输出仍是 `.failed("no answer")`（它们总会打印状态行）；`rules(_:)` 改用它。`FirewallTests.testEmptyNFTListingIsAnEmptyRuleset` 覆盖。

## 测试与验证

- 新增 `Foundation/MachineStatus/Tests/MachineStatusTests/ExtendedMetricsTests.swift`（13 个用例）与
  `Foundation/MachineStatusView/Tests/MachineStatusViewTests/MonitorHistoryStoreTests.swift`（7 个用例）、`MonitorAlertTests.swift`（4 个用例）。
- 本地 `ios-build Application/TamioMobile`（`XCODE_XCCONFIG_FILE=/tmp/noicon.xcconfig`）→ `** BUILD SUCCEEDED **`；
  每跑满 3 次清一次 `Application/TamioMobile/build/x86sim`。
- 云端 `swift-tests`（含 MachineStatus、MachineStatusView、TamioModule）+ `build-simulator` 结果见交付时的 CI 链接。

## 已知限制

- CPU 温度依赖 Linux sysfs（`thermal_zone` / `hwmon`）；macOS / 无温度传感器的虚拟机显示未知。
- GPU 温度只读 NVIDIA `temperature.gpu` 与 Linux DRM `temp1_input`；其他驱动显示未知。
- SMART 只有整体健康判定（`smartctl -H`），不读属性表、不读剩余寿命百分比；需要 `smartctl` 以当前用户可读权限运行。
- 历史保留 7 天 / 240 点，按「最近 240 次成功采样」计；不写数据库。
- iOS 本地通知（`UNUserNotificationCenter`）未做，告警只在界面高亮与总览卡片展示。
- 服务端持续采集仅为文档评估（见上），未实现。

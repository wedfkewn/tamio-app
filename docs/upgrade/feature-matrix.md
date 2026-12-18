# Tamio 功能对照表 — 终版四分类（六阶段交付后）

- 对象：`wedfkewn/tamio-app` `main`（阶段一～六全部合入后）
- 起点：三仓库只读审计（`main` @ `0c805ec`，v0.10.2）；上游对照 `zxfccmm4/tamio`；参考 `lollipopkit/ServerBox`（AGPL，**只做功能对照，不复制源码**）
- 图例：✅ 已完整实现（有单测 / CI 或原有能力）　🟡 部分实现 / 有明确限制　⬜ 尚未实现　⛔ 受 iOS / 系统限制

> 本表为终版：把各阶段「原审计 → 交付后」的最终状态一次列清。逐项交付细节与文件路径见各 `phase-N-plan.md`。

## 总览

| 阶段 | ✅ | 🟡 | ⬜ | ⛔ | 一句话结论 |
|---|---:|---:|---:|---:|---|
| 一 SSH 核心 | 20 | 4 | 4 | 1 | 连接管理补全（退避 / 网络切换 / 延迟 / 分类）；Tmux 等模块层完成，部分 UI 未接线 |
| 二 可视化运维 | 30+ | 3 | 3 | 0 | 六大 Server Tools 落地 iOS/iPadOS（Systemd / 进程 / 容器 / 定时任务 / 防火墙 / 包管理） |
| 三 监控增强 | 22 | 3 | 1 | 1 | 温度 / 频率 / GPU 温度 / 在线用户 / SMART / 硬件 + 快慢采样 + 历史落盘 + 阈值告警 |
| 四 SFTP 增强 | 20 | 4 | 1 | 0 | 暂停续传 / 搜索收藏 / 权限属主 / 压缩解压 / 富媒体预览 / .bak 编辑 / 分享拖拽 |
| 五 网络与 Tailscale | 16 | 4 | 1 | 1 | Tailscale 设备导入 + 多地址自动选路 + 网络诊断工具箱；Mosh 评估不引入 |
| 六 Apple 原生 | 12 | 3 | 1 | 2 | Widget / 三套 Live Activity / App Intents 补全 / Spotlight / 本地通知；Handoff 评估不接入 |

## 第一阶段：SSH 核心能力增强

### 1. 连接管理

| 需求 | 终态 | 说明 |
|---|---|---|
| 自动断线重连 | ✅ | `TerminalContext` / `PortForwardContext` 自动重连；`ReconnectPolicy` 指数退避 + 抖动（终端最多 3 次；隧道 3 次） |
| 指数退避重连 | ✅ | 替换原固定 10 s / 3 s；连接稳定后重置 |
| SSH KeepAlive | ✅ | `NSRemoteShell` 既有（`libssh2_keepalive_config`） |
| 网络切换检测 | ✅ | `NetworkPathWatcher` 共享模块（`NWPathMonitor`，0.4 s 防抖） |
| 前后台生命周期 | ⛔ | iOS 后台约 30 s 挂起限制依旧（`BackgroundGraceController` / `LiveStatusCenter.setPaused`） |
| 多连接并发管理 | ✅ | 终端多会话、监控槽位、`SSHConnectionPool` |
| 连接延迟检测 | ✅ | `TCPLatencyProbe` + `ConnectionLatencyStore`（20 条历史） |
| SSH Host Key 校验 | ✅ | `KnownHosts` 既有（TOFU / 变更拒绝） |
| 连接异常分类与诊断 | ✅ | `SSHErrorClassifier` 10 类 + 建议；`SSHConnectionDiagnostics` 四步诊断（阶段五接线） |
| 连接历史 | ✅ | `TamioStore.recentRecord` 既有 |

### 2. Tmux 管理（新模块）

| 需求 | 终态 | 说明 |
|---|---|---|
| 自动检测 / 不强制安装 | ✅ | `TmuxController.availability()` 三态（unknown / missing / available） |
| 会话创建 / 查看 / 重命名 / 连接 / 关闭 | ✅ | `TmuxCommands` / `TmuxController` 模块层 + 单测 |
| 窗口 / 窗格查看 | ✅ | `TmuxParser` 解析 |
| 断线恢复远程会话 | ✅ | 模块层（普通 SSH 与持久化 tmux 会话两种模式） |
| iOS 界面 | ⬜ | 未接到终端界面；目前只能由代码调用控制器 |

### 3. 终端增强（Ghostty 保留）

| 需求 | 终态 | 说明 |
|---|---|---|
| 多标签页 / 终端搜索 / 快捷键栏 / 主题字体 | ✅ | 原有能力 |
| 快捷命令置顶收藏 | ✅ | `RDSnippet.isPinned` |
| 参数模板 `{{param}}` | 🟡 | `SnippetTemplate` 解析 / 渲染已交付；**填表交互 UI 未做** |
| 客户端命令历史 | 🟡 | `CommandHistoryStore`（仅内存、`SecretPromptGate` 不记密码）；**检索面板 UI 未做** |
| 批量执行（二次确认） | ✅ | `SnippetExecuteView`；阶段六接 Live Activity |
| iPad / macOS 分屏终端 | ⬜ | 仅评估（需改 `TamioTerminal` 表面管理） |
| 外接键盘 UIKeyCommand HUD | ⬜ | 未做 |

### 4. SSH 隧道

| 需求 | 终态 | 说明 |
|---|---|---|
| Local / Remote / Dynamic(SOCKS5) | ✅ | 既有 |
| 配置持久化 / 启停 / 重连 | ✅ | 既有 + 退避策略 |
| 流量统计 | ⬜ | 未实现（数据通路在 ObjC 转发类，Linux 无工具链验证） |
| 端口冲突检测 | ✅ | `PortForwardValidator`（Local / Remote / Dynamic 启动前） |
| 跳板机链路 | 🟡 | `JumpChainFormatter` 文案 + 环路检查；**拓扑可视化 UI 未做** |

## 第二阶段：服务器可视化运维

| 需求 | 终态 | 说明 |
|---|---|---|
| Systemd 服务列表 / 启停 / 启停自启 / journalctl | ✅ | `SystemdController` + iOS `ServicesView` / `JournalView`（级别、文本过滤） |
| 进程列表 / 排序 / 搜索 / 树 / 运行时间 / 任意信号 / nice | ✅ | `Processes/` + iOS `ProcessesView`；`startTag` 防 PID 复用误杀；`LC_ALL=C` |
| Docker / Podman 自动识别（三态） | ✅ | `ContainerController`（unknown / missing / available；daemon 无权限单独报错） |
| 容器 启停 / 重启 / 删除（二次确认）/ 日志 / 详情 | ✅ | iOS `ContainersView`；删除 / 强删确认 |
| 镜像 / 网络 / 卷 / Compose 列表 | ✅ | `ContainersView` 四类只读列表 |
| 容器终端 exec / 创建容器 / Compose 起停 | ⬜ | 未做 |
| 定时任务：crontab 原子替换 + 冲突检测 | ✅ | `CronCommands` 单往返带 cksum；`CronParser` 五段表达式 + `@daily` 等 |
| Systemd Timer 列表 / 启停 | ✅ | `Cron` 模块 + iOS `CronView` |
| 下次执行时间（服务器时区） | ✅ | `CronExpression.nextRun` 按服务器时区计算 |
| 防火墙 UFW / firewalld / nftables | ✅ | `Firewall` 模块：四态识别（无 / 无权限 / inactive / 有规则）、端口 / IP 校验 |
| 防火墙防锁死 + 快照 + 60 秒后台回滚 | ✅ | 核对 SSH 端口与 `$SSH_CONNECTION`；`setsid` 脱离通道 60 s 回滚；`confirm` 保留；iOS 倒计时 + 保留按钮 |
| 软件包 APT / Pacman / DNF | ✅ | `Packages` 模块 + iOS `PackagesView`：列表 / 过滤 / 安装 / 卸载 / 全量升级（确认）/ needsTerminal 切终端 |
| 软件包远程搜索 | ⬜ | 只过滤已安装 / 可更新列表 |
| 六个工具 iOS 入口 + iPad 自适应 + 三态 | ✅ | `ServerToolsView` 六工具；错误 / 空 / 未知分别提示；依赖 Live Server Status 会话 |
| macOS 端 UI | 🟡 | 仅保留原 macOS Processes 页改动（阶段二第一批），冻结不再新增 |

## 第三阶段：服务器监控增强

| 需求 | 终态 | 说明 |
|---|---|---|
| CPU 温度 / 频率 | ✅ | Linux `thermal_zone` / `hwmon` / `cpufreq` / `cpuinfo`；无传感器 → 未知 |
| GPU 温度 | ✅ | NVIDIA `temperature.gpu` + Linux DRM；其余 → 未知 |
| 在线用户 | ✅ | `who` 解析（用户 / TTY / 来源 / 登录时间） |
| 磁盘 SMART | ✅ | `smartctl -H` 低频（5 分钟）采集；missing / noPermission / unknown 三态 |
| 硬件 / 内核 / 架构 / 主板 | ✅ | `uname -rm`、`/proc/cpuinfo`、DMI |
| 快慢分离 + 独立采样频率 | ✅ | `MonitorCadence`；`refreshSlowInfo` 独立 `Task` 不阻塞基础循环 |
| 前后台动态调频 | ✅ | 复用 `LiveStatusCenter` |
| 历史持久化 | ✅ | `MonitorHistoryStore`：240 点 / 7 天 JSON，后台队列写 |
| 阈值告警 | ✅ | `MonitorThresholdCenter` + `MonitorAlertEvaluator` + iOS banner / 总览卡 / 本地通知 |
| iOS Swift Charts 扩展卡片 + 总览 | ✅ | `MonitorExtendedSections` + `MonitorFleetAlertsCard` |
| 服务端持续采集 | ⬜ | 仅 `phase-3-plan.md` 评估设计，不强制实现 |

## 第四阶段：SFTP 文件管理增强

| 需求 | 终态 | 说明 |
|---|---|---|
| 多选 / 并发 / 进度 / 速率 / ETA | ✅ | 既有 `TransferQueue` |
| 暂停 / 恢复 | ✅ | `.paused` 态 + Pause / Resume 按钮 |
| 上传断点续传 | ✅ | `.tamio-part` + `UploadResume` 账本；进度从 offset 起 |
| 远程搜索 | ✅ | `RemoteFileSearch`（通配 + find 命令构造 / 解析） |
| 远程收藏夹 | ✅ | `RemoteFavoritesStore`（按服务器） |
| chmod / chown | ✅ | `RemoteFilePermissions` + iOS 权限编辑器（八进制 + rwx）/ 属主修改 |
| 压缩 / 解压 | ✅ | zip / tar.gz / tgz / tar.bz2 / tar.xz；单引号转义；冲突提示 |
| 图片 / PDF / 音视频 / Markdown 预览 | ✅ | `RemoteFilePreviewView`（PDFKit / AVKit / Markdown） |
| 保存前 `.bak` 备份 + 行号 + 查找 / 替换 | ✅ | `FileTransferContext+Editing`、`TextFindReplace`；未上传成功不提示成功 |
| 分享 / 拖拽 / 文件 App | ✅ | `ShareLink` / `UIActivityViewController` / 拖拽 |
| FileProvider Extension | ⬜ | 评估后不做（需独立 Extension + 签名 / 凭据共享），记入 known-limitations |

## 第五阶段：网络与 Tailscale

| 需求 | 终态 | 说明 |
|---|---|---|
| Tailscale IP / MagicDNS 校验 | ✅ | 100.64.0.0/10 + `*.ts.net`；`NetworkAddressRules` |
| 授权 API 拉取设备列表 | ✅ | `TailscaleAPIClient`（Bearer token 存 Keychain，不写日志） |
| 设备在线状态 / 一键导入 SSH 主机 | ✅ | `TailscaleView` + `TailscaleImporter` |
| 多地址（公网 / LAN / Tailscale） | ✅ | `RDMachine.alternateEndpoints` + `EditMachineView` |
| 自动选择可用地址 | ✅ | `AddressAutoSelector` 并发 TCP 探测 + 300 s 缓存 + `dialTarget` 接线 |
| DNS 查询 | ✅ | `DNSLookup`（系统 `getaddrinfo`；不支持指定 DNS / MX 等） |
| TCP 端口连通性测试 | ✅ | `PortConnectivity`（1…65535） |
| 延迟监控 | ✅ | `LatencyMonitorCenter` + Swift Charts + `ConnectionLatencyStore` |
| SSH 连接诊断 | ✅ | 四步（DNS / TCP / HostKey / 登录）同一 dial 目标；`SSHErrorClassifier` 建议 |
| 本机 / 远程网络信息 | ✅ | `LocalNetworkInfo`、`RemoteNetworkInfo` |
| Ping / Traceroute | ✅ | iOS 沙盒无 ICMP → 经 SSH 在服务器上执行（校验 + `ShellQuote.single`） |
| Mosh | ⬜ | 评估结论：不引入（`phase-5-mosh-eval.md`） |
| iOS 工具箱页面 + 5 语种本地化 | ✅ | `NetworkToolsView` / `TailscaleView` |

## 第六阶段：Apple 原生体验

| 需求 | 终态 | 说明 |
|---|---|---|
| WidgetKit 桌面 + 锁屏小组件 | ✅ | `TamioServerStatusWidget`（small / medium / accessoryRectangular）；App Group 脱敏快照；deep link 直达详情 |
| ActivityKit 会话 Live Activity | ✅ | 既有 `TamioSessionLiveActivity` |
| ActivityKit 传输进度 | ✅ | `TamioTransferAttributes` + `TransferLiveActivityCenter` |
| ActivityKit 批量命令状态 | ✅ | `TamioBatchAttributes` + `BatchLiveActivityCenter`（`SnippetExecuteContext`） |
| ActivityKit 持续运维进度 | ✅ | `TamioOpsAttributes` + `OpsLiveActivityCenter`（防火墙回滚倒计时、包操作） |
| App Intents：快速连接 / 执行命令 / 读终端 / 发送输入（既有） | ✅ | `OpenServerTerminalIntent`、`RunSSHCommandIntent`、`ReadTerminalOutputIntent`、`SendTerminalInputIntent` |
| App Intents：收藏命令 / 服务器状态 / 打开远程目录 | ✅ | `RunFavoriteSnippetIntent`、`GetServerStatusIntent`、`OpenRemoteDirectoryIntent`（已进 App Shortcuts） |
| Deep Link 路由 | ✅ | `TamioDeepLink`：server detail / terminal / files / session / assistant |
| Spotlight 主机搜索 | ✅ | `HostSpotlightIndexer` + `CSSearchableItem` 点击跳转 |
| iPad 多窗口 | ✅ | `UIApplicationSupportsMultipleScenes = YES`（生成的 manifest 已核对）+ SwiftUI `WindowGroup`（真机布局待在清单确认） |
| iOS 本地通知 | ✅ | `NativeNotificationCenter`：传输完成 / 失败、阈值告警 |
| 应用锁（Face ID）/ Keychain / iCloud 同步 / 深浅色 | ✅ | 既有 |
| Handoff | ⬜ | 评估后不接入（`phase-6-handoff-eval.md`） |
| macOS 菜单栏 | 🟡 | 既有（macOS 冻结） |

## 五大入口（iOS / iPadOS 收口核对）

| 入口 | 内容 | 状态 |
|---|---|---|
| 主机 | 主机列表 / 分组 / 在线卡片 / 服务器详情 / 监控 / Server Tools / 多地址编辑 | ✅ |
| 终端 | 多标签 Ghostty 会话 / 搜索 / 快捷键栏 / 批量执行 / Session Live Activity | ✅（分屏、历史面板、Tmux UI 见上） |
| 文件 | SFTP 浏览 / 传输队列 / 预览 / 编辑 / 权限 / 归档 / 收藏 / 搜索 | ✅ |
| 工具 | Server Tools 六工具 + Network Tools + Tailscale | ✅ |
| 设置 | 外观 / 安全 / 同步 / 更新 / 关于（致谢上游）/ 阈值告警 / 通知 | ✅ |

## 与 ServerBox 的差异（只读对照）

- ServerBox 有而 Tamio 仍无：Watch 应用、FileProvider 扩展、Mosh、服务端持续采集常驻守护、远程包搜索。
- Tamio 有而 ServerBox 没有：原生 Ghostty 终端、本地终端、iCloud 端到端加密同步、3D 地球总览、App Intents、SFTP 分块断点续传与原子写冲突检测、多跳 ProxyJump 链路。
- ServerBox 为 AGPL：**只做功能对照，不读取 / 不复制其源代码**。

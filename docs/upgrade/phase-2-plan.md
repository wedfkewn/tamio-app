# 第二阶段：服务器可视化运维 — 实施计划与交付记录

基线 `main` @ `5b6b7f9`（阶段一已合入）；分支 `feat/phase2-ops`。工作包顺序按 `审查` 的建议：
Systemd / Journalctl / 进程管理 → Docker·Podman → 定时任务 → 防火墙 → 软件包管理。

图例：✅ 已交付并有单测；🟡 仅模块层或部分交付；❌ 未做。

## 原则

- 全部通过既有 SSH 通道（`NSRemoteShell.beginExecute`）执行，不要求服务器安装任何额外程序。
- 每个命令由 `TamioModule` 的纯函数构造：用户可控值一律 `ShellQuote.single` 并做字符白名单校验（单元名、PID、信号、nice 范围）。
- 状态不明就显示未知：未连接 / 无回答 ≠ 未安装（沿用阶段一 `availability` 的口径）。
- 破坏性操作（信号、停服务、删容器、改防火墙）先确认，再执行，并把结果如实回报。

## WP1 进程管理补全

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 列表解析（PID / PPID / 用户 / CPU% / MEM% / RSS / 运行时间 / 状态 / 启动时间 / 命令行） | `ServerProcess`、`ProcessListParser.parse`；Linux `etimes` 与 BSD `etime` 两种 `ps` 输出都认 | `Processes/ServerProcess.swift` | `ProcessListTests` | ✅ |
| START_ID 防误杀 | 每行带 `startTag`（`lstart` 规范化）；`ProcessCommands.kill` 在发信号前用 `ps -o lstart= -p $pid` 再核对一次，PID 已被复用（时间不符）就不发；PID 0/1 直接拒绝 | `Processes/ProcessCommands.swift` | `ProcessListTests`（`testKillChecksTheStartTagFirst` 等） | ✅ |
| 进程树 | `ProcessTree.rows(for:matching:)`：按 PPID 先序展开、兄弟按 PID 排序；搜索保留匹配项的全部祖先；父进程不在快照里当作根；父 PID 成环也照样列出 | 同上 | `ProcessListTests` | ✅ |
| 运行时间 | `ProcessFormat.uptime`（"3d 4h" / "2h 5m" / "45s"）；macOS 进程页新增 Uptime 列 | 同上、`MacProcessesAndContainers.swift` | `ProcessListTests` | ✅ |
| 信号 | `ProcessSignal`（TERM/KILL/INT/HUP/QUIT/STOP/CONT/USR1/USR2）；输出以标记回报 已发送 / 进程已不在 / 已换进程 / 失败原因 | `Processes/ProcessCommands.swift` | `ProcessListTests` | ✅ |
| nice | `ProcessCommands.renice`，只接受 -20…19 与 PID > 1 | 同上 | `ProcessListTests` | ✅ |
| macOS 二次确认 | `MacProcessesTab` 发信号前用 `Dialogs.requiresConfirmation(always: true)` 确认（不受「关闭前询问」总开关影响），确认后走带 startTag 校验的 kill | `Application/Tamio/Interface/Monitor/MacProcessesAndContainers.swift` | 编译验证 | ✅ |
| 界面补全 | 进程详情、任意信号菜单、nice 输入框、iOS 侧进程页接入模块 | — | — | ❌（本轮只做了 macOS 进程页的解析 / 运行时间 / 确认 / 防误杀） |

## WP2 Systemd 与 Journalctl（新模块）

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 服务列表 | `SystemdUnit`（load / active / sub / description，`isRunning` / `isFailed` / `isLoaded`）；解析 `systemctl list-units --type=service --all --no-legend --no-pager --plain`（含旧版 `●` 标记行、脚注过滤）；`list-unit-files` → 自启状态 | `Systemd/SystemdModels.swift`、`Systemd/SystemdParser.swift`、`Systemd/SystemdCommands.swift` | `SystemdTests` | ✅ |
| 生命周期 | 启动 / 停止 / 重启 / 重新加载 / enable / disable / is-enabled / status 命令；`SystemdCommands.isValidUnitName` 白名单（拒绝 `-` 开头、空格、`;`、换行等） | `Systemd/SystemdCommands.swift` | `SystemdTests` | ✅ |
| Journalctl | `journalctl -u <unit> -n N --no-pager -o json`，可按 `-p` 级别、`--since`、`--grep` 过滤（值经 ShellQuote）；`JournalEntry`、`JournalPriority`；JSON 行解析（非 UTF-8 的 MESSAGE 字节数组按 UTF-8 解码并替换坏字节，不丢行） | `Systemd/SystemdParser.swift`、`Systemd/SystemdModels.swift` | `SystemdTests` | ✅ |
| 可用性 | `SystemdAvailability.unknown / missing / available(version:)`；`detect` 同时检查 `/run/systemd/system` 与 `systemctl`；未连接或空回答为 `.unknown`，绝不冒充「未安装」 | 同上、`Systemd/SystemdController.swift` | `SystemdTests`（`testAvailabilityUnknownIsNotMissing`、`testAnUnconnectedShellAnswersUnknown`） | ✅ |
| 控制器 | `SystemdController`（与 `TmuxController` 同形：`run` / `availability` / `units` / `unitFileStates` / `journal` / start·stop·restart·reload·enable·disable·status） | `Systemd/SystemdController.swift` | `SystemdTests` | ✅ |
| 服务界面 | macOS / iOS 的 Services 页（列表、启停按钮、日志面板、筛选） | — | — | ❌（下一轮：模块已可被 UI 直接调用） |

## WP3 Docker / Podman（未开始）

- 复用现有 `ServerInspector` 的 `docker ps` / `docker stats` 片段，抽出到 `TamioModule` 的 `ContainerEngine` 模型 + 命令 + 解析；
- Podman 自动识别（`command -v docker` 否则 `podman`，或两者都有时 `docker context` 判断）；
- 创建 / 删除容器、镜像 / 网络 / 卷 / Compose、详情、实时日志；危险操作确认。
- 状态：❌

## WP4 定时任务（未开始）

- Crontab 查看 / 编辑（`crontab -l`、写临时文件再 `crontab -` 原子替换）、Systemd Timer、Cron 表达式解析与下次执行时间预览（纯 Swift 解析器 + 单测）。状态：❌

## WP5 防火墙（未开始）

- UFW / firewalld / nftables 自动识别、规则查看 / 增删、端口与白名单、防锁死（修改前检查 SSH 端口与当前连接）、回滚（保存快照并在超时未确认时恢复）。状态：❌

## WP6 软件包管理（未开始）

- 识别 APT / Pacman / DNF；已装查询、搜索、可更新列表、安装 / 卸载 / 升级、日志；需要交互输入时切到终端。状态：❌

## 本轮交付摘要

- 新增 `Foundation/TamioModule/Sources/TamioModule/Processes/`（`ServerProcess.swift`、`ProcessCommands.swift`）与 `Systemd/`（`SystemdModels.swift`、`SystemdParser.swift`、`SystemdCommands.swift`、`SystemdController.swift`）。
- 新增测试 `ProcessListTests.swift`、`SystemdTests.swift`。
- macOS `MacProcessesTab`：改用共享解析（`ProcessListParser.listCommand`）、新增 Uptime 列、发信号前二次确认、信号走带 startTag 校验的命令并如实显示结果。
- 新增本地化 3 条（`PID %lld is no longer running`、`PID %lld now belongs to another process; nothing was sent`、`Could not signal PID %lld`）到双端 5 语种。

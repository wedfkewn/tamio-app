# 第二阶段：服务器可视化运维 — 实施计划与交付记录

基线 `main` @ `5b6b7f9`（阶段一已合入）；分支 `feat/phase2-ops`。工作包顺序按 `审查` 的建议：
Systemd / Journalctl / 进程管理 → Docker·Podman → 定时任务 → 防火墙 → 软件包管理。

图例：✅ 已交付并有单测；🟡 仅模块层或部分交付；❌ 未做。

## 平台范围（2026-12-18 起）

- 后续增量开发（阶段二～六的新功能、UI 接线、交互打磨、5 语种本地化）**聚焦 iOS / iPadOS**（`Application/TamioMobile`）与共享层 `Foundation/`。
- **停止** macOS 端（`Application/Tamio`）的新功能与 UI 投入：本批之后不再在 macOS 端新建页面或接线；第六阶段的 macOS 专属能力（如 macOS 应用锁）不做。
- 保留 `Application/Tamio` 既有代码不破坏：`build-macos` 编译保持绿色，不为通过编译删除原有功能。
- 本地编译快检用 `ios-build Application/TamioMobile`，远端验收用 GitHub Actions 的 `swift-tests` + `build-simulator`（并保持 `build-macos` 不破）。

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
| 界面补全 | iOS `ProcessesView`：列表（CPU / 内存 / PID 排序、搜索）、进程树切换、进程详情、任意信号菜单（全部先二次确认，走带 startTag 校验的 `ProcessCommands.kill` 并如实回报已发送 / 已不在 / 已换进程）、nice −20…19 步进（`ProcessCommands.renice`） | `TamioMobile/Interface/ServerTools/ProcessesView.swift` | 模块单测见 `ProcessListTests`；iOS 编译 + `build-simulator` | ✅ |

## WP2 Systemd 与 Journalctl（新模块）

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 服务列表 | `SystemdUnit`（load / active / sub / description，`isRunning` / `isFailed` / `isLoaded`）；解析 `systemctl list-units --type=service --all --no-legend --no-pager --plain`（含旧版 `●` 标记行、脚注过滤）；`list-unit-files` → 自启状态 | `Systemd/SystemdModels.swift`、`Systemd/SystemdParser.swift`、`Systemd/SystemdCommands.swift` | `SystemdTests` | ✅ |
| 生命周期 | 启动 / 停止 / 重启 / 重新加载 / enable / disable / is-enabled / status 命令；`SystemdCommands.isValidUnitName` 白名单（拒绝 `-` 开头、空格、`;`、换行等） | `Systemd/SystemdCommands.swift` | `SystemdTests` | ✅ |
| Journalctl | `journalctl -u <unit> -n N --no-pager -o json`，可按 `-p` 级别、`--since`、`--grep` 过滤（值经 ShellQuote）；`JournalEntry`、`JournalPriority`；JSON 行解析（非 UTF-8 的 MESSAGE 字节数组按 UTF-8 解码并替换坏字节，不丢行） | `Systemd/SystemdParser.swift`、`Systemd/SystemdModels.swift` | `SystemdTests` | ✅ |
| 可用性 | `SystemdAvailability.unknown / missing / available(version:)`；`detect` 同时检查 `/run/systemd/system` 与 `systemctl`；未连接或空回答为 `.unknown`，绝不冒充「未安装」 | 同上、`Systemd/SystemdController.swift` | `SystemdTests`（`testAvailabilityUnknownIsNotMissing`、`testAnUnconnectedShellAnswersUnknown`） | ✅ |
| 控制器 | `SystemdController`（与 `TmuxController` 同形：`run` / `availability` / `units` / `unitFileStates` / `journal` / start·stop·restart·reload·enable·disable·status） | `Systemd/SystemdController.swift` | `SystemdTests` | ✅ |
| 服务界面 | iOS `ServicesView`（列表 / 搜索 / 三态、详情、start·stop·restart·reload·enable·disable，停止 / 重启 / 禁用先确认，`systemctl status` 原样回显）与 `JournalView`（`journalctl -o json`、级别筛选、关键字过滤、错误与空列表分开） | `TamioMobile/Interface/ServerTools/ServicesView.swift`、`JournalView.swift` | 模块单测见 `SystemdTests`；iOS 编译 + `build-simulator` | ✅ |

## WP3 Docker / Podman（模块层已交付，UI 未接线）

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 引擎识别 | `ContainerCommands.detect`：`command -v docker` 否则 `podman`，都没有才输出 `container-missing`；`ContainerEngineAvailability.available(engine:version:) / .missing / .unknown` —— 没有回答或无法回答是 `.unknown`，不是「未安装」 | `Containers/ContainerCommands.swift`、`Containers/ContainerModels.swift` | `ContainerTests`（`testAvailabilityIsThreeStates`） | ✅ |
| 容器列表 | `docker ps -a --format '{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}\t{{.Ports}}'`（`LC_ALL=C`）；`ContainerSummary`（`isRunning`）；无 12+ 位十六进制 ID 的行（如报错文本）被丢弃 | `Containers/ContainerParser.swift` | `ContainerTests`（`testContainersAreParsed`、`testContainerRowsWithoutAValidIDAreSkipped`） | ✅ |
| 实时资源 | `stats --no-stream`；`ContainerStats` 的 CPU% 与内存 / 网络 / 块设备用量，单位字符串（`0B`、`12.3kB`、`45.6MiB`、`1.5GiB`、`TiB`…）→ 字节；解析不了的列给 `nil`，不冒充 0；内存上限为 0 时 `memoryPercent` 为 `nil` | `Containers/ContainerParser.swift`、`Containers/ContainerModels.swift` | `ContainerTests`（`testStatsWithUnits`、`testUnknownUnitsAreNilNotZero`） | ✅ |
| 启停 / 重启 / 删除 / 日志 | `ContainerCommands.start/stop/restart/remove(force:)/logs(lines:timestamps:)`；容器名与 ID 先过白名单（字母数字 `_ . -`，字母或数字开头，≤128）再 `ShellQuote.single`，其余一律拒绝（返回 `nil`，不生成命令）；`logs --tail` 夹在 1…5000 | `Containers/ContainerCommands.swift` | `ContainerTests`（`testCommandsQuoteValidReferencesAndRefuseOthers`） | ✅ |
| 镜像 / 网络 / 卷 / Compose | `images`、`network ls`、`volume ls`（`LC_ALL=C` + 制表符模板）；`compose ls -a --format json`（旧版 CLI 打印报错文本 → 空列表，不崩溃） | 同上、`Containers/ContainerParser.swift` | `ContainerTests`（`testImagesNetworksVolumes`、`testComposeProjectsFromJSON`） | ✅ |
| 容器详情 | `inspect` JSON → `ContainerDetail`：镜像、命令、状态、启动/结束时间、重启策略、健康、挂载、网络；**环境变量只计数不保留**（常含口令） | `Containers/ContainerParser.swift` | `ContainerTests`（`testInspectReadsTheEssentialsAndCountsEnvironment`、`testInspectWithoutOptionalSections`） | ✅ |
| 控制器 | `ContainerController`（`run` / `availability` / `containers` / `stats` / `images` / `networks` / `volumes` / `composeProjects` / `inspect` / `logs` / `start`·`stop`·`restart`·`remove`）；未连接时查询返回 `nil`（问不到），空数组表示「问了，是空的」 | `Containers/ContainerController.swift` | `ContainerTests`（`testAnUnconnectedShellAnswersNil`） | ✅ |
| 创建容器 / 进入容器终端 / 删除二次确认 / Compose 起停 / 后端改成实时 `stats` 流 | — | — | — | ❌ |
| Docker / Podman 界面（容器列表、启停按钮、日志面板、详情） | iOS `ContainersView`：引擎四态（检测中 / 未知 / 未安装 / 可用）；容器、镜像、网络、卷、Compose 五个分页；启停 / 重启、删除（Remove / Force Remove 二次确认）、`inspect` 详情、`logs` 查看；守护进程不可达或无权限时显示 `lastError` 原文而不是空列表 | `TamioMobile/Interface/ServerTools/ContainersView.swift` | 模块单测见 `ContainerTests`；iOS 编译 + `build-simulator` | ✅ |
| 进入容器终端 / 创建容器 / Compose 起停 | — | — | — | ❌（未做，留待后续） |

## WP4 定时任务（模块层已交付，UI 未接线）

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| Cron 表达式解析与构建 | `CronExpression`：5 字段与 `@daily`/`@weekly`/`@monthly`/`@yearly`/`@annually`/`@midnight`/`@hourly`；步长 `*/n`、`a-b/n`、`5/15`，范围、列表、月/周英文名；范围校验（`60` 分、`24` 时、`0` 日、`13` 月、`8` 周、`*/0`、倒序范围一律 `nil`）；`@reboot` 无排程返回 `nil`；周 7 归一为 0 | `Cron/CronExpression.swift` | `CronTests`（`testStepsRangesListsAndNames`、`testWhatCronWouldRejectIsNil`、`testMacros`） | ✅ |
| 下次执行时间（服务器时区） | `nextDate(after:timeZone:)` 在**服务器时区**的日历里计算（`date +%z` → `TimeZone`），严格晚于当前时刻、分钟级准确；Vixie cron 的 DOM/DOW 规则（两者都受限时任一命中即可）；永不存在的日期（2 月 30 日）返回 `nil`，不伪造 | 同上；`CronParser.parseUTCOffset` | `CronTests`（`testNextRunIsStrictlyAfterAndMinuteAccurate`、`testNextRunCrossesMidnightMonthsAndWeekdays`、`testDayOfMonthAndWeekdayFollowVixieCron`、`testNextRunUsesTheServerTimeZone`） | ✅ |
| 可视化构建器 | `everyMinutes` / `hourly` / `daily` / `weekly` / `monthly` 越界一律 `nil` | 同上 | `CronTests`（`testBuildersStayInRange`） | ✅ |
| Crontab 文档 | `CrontabDocument`：逐行往返，注释 / `SHELL=` / `MAILTO=` / 空行 / 认不出的行**原样写回**，用户没改的行一个字节都不动（保留原始空格与写法）；新增、替换、停用（`# tamio-disabled: ` 前缀）、启用、删除；命令含换行一律拒绝；`nextRun` 跳过已停用条目取最早 | `Cron/CrontabDocument.swift` | `CronTests`（`testCrontabIsReadAndRoundTripsUnchanged`、`testUnusualSpacingAndUnknownLinesAreKeptVerbatim`、`testAddingEditingDisablingAndRemoving`、`testNextRunSkipsDisabledEntriesAndPicksTheEarliest`） | ✅ |
| Crontab 原子替换 + 冲突检测 | `CronCommands.readCrontab`：`crontab -l` 用哨兵区分 有内容 / 没有 crontab / 读失败 —— **读失败绝不当作空 crontab**；`CronCommands.write`：新内容写到 `mktemp` 临时文件后 `crontab <file>` 整份安装；写入前比较服务器当前 crontab 的 `cksum` 与读取时的校验和，不一致输出 `cron-changed` 且不写；输出 `cron-ok` / `cron-error`（附 CLI 原话） | `Cron/CronCommands.swift`、`Cron/CronParser.swift`、`Cron/CronController.swift` | `CronTests`（`testCrontabReadAnswers`、`testWriteResultAnswers`、`testWriteCommandIsAtomicAndChecksTheChecksum`） | ✅ |
| Systemd Timer | `systemctl list-timers --all` 行解析（NEXT / LAST 日期按服务器时区解析，`-` 与 `n/a` 为 `nil`；报错文本行忽略）；启停 / enable / disable 复用 `SystemdCommands` 的单元名校验 | `Cron/CronParser.swift`、`Cron/CronController.swift` | `CronTests`（`testTimerRowsAreParsed`、`testAnUnconnectedShellAnswersNil`） | ✅ |
| 定时任务界面（列表、新建表单、启停按钮、下次执行预览） | iOS `CronView`：crontab 快照 + Systemd Timer 两个分页；条目启停 / 删除（确认）、新建与编辑表单（`CronExpression` 校验 + 下次执行预览）；写回带读取时的校验和（`cron-ok` / `cron-changed` / 失败 / 未知 分别回显）；下次执行时间按服务器时区（`date +%z`）计算 | `TamioMobile/Interface/ServerTools/CronView.swift` | 模块单测见 `CronTests`；iOS 编译 + `build-simulator` | ✅ |

## WP5 防火墙（模块层已交付，UI 未接线）

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 自动识别 + 四态 | `FirewallCommands.detect`（`command -v ufw` → `firewall-cmd` → `nft` → `firewall:none`）；`FirewallAvailability.available(kind) / missing / noPermission / unknown`；`FirewallParser.permissionDenied` 识别 EPERM / "you need to be root" / sudo 口令提示，无权限不当「没有」 | `Firewall/FirewallCommands.swift`、`Firewall/FirewallParser.swift`、`Firewall/FirewallModels.swift` | `FirewallTests`（`testAvailabilityHasFourStates`、`testPermissionIsNotMissing`） | ✅ |
| 规则读取 | ufw `status numbered`（规则号、端口/协议、ALLOW/DENY、来源、`(v6)` 列、范围端口、尾部注释）；firewalld `--list-all`（`ports:` 与 `rich rules:`，兼容真实多行的缩进 `rule …` 续行与旧式同行写法，富规则 id 保留完整 `rule …` 文本）；nft `nft -a list ruleset` 链内 `dport ... accept/drop/reject`、`saddr`、`# handle N`（handle 作删除 id，展示文本剥掉 `# handle N`，并按 `table`/`chain` 头记录 `nftTarget`）。三态：规则（可为空）/ 未开启（ufw `Status: inactive`、firewalld 未运行 → `FirewallRulesRead.inactive`）/ 读失败或认不出 → `failed`；拒绝 ≠ 空规则（`FirewallRulesRead.rules / inactive / noPermission / failed`，`FirewallParser.parseRuleState`） | `Firewall/FirewallParser.swift`、`Firewall/FirewallController.swift` | `FirewallTests`（`testUFWRules`、`testFirewalldRulesFromRealMultilineOutput`、`testFirewalldRulesInlineFormAlsoReads`、`testNFTablesRulesFromAnnotatedOutput`、`testRuleStateDistinguishesInactiveAndUnknown`） | ✅ |
| 端口 / IP 校验 | 端口 1…65535；`isValidIPv4`（点分四段、无前导零，和 inet_pton 同口径）与 `isValidIPv4OrCIDR`（0…32）；不合法的地址直接 `nil`，不生成命令 | `Firewall/FirewallParser.swift` | `FirewallTests`（`testIPv4AndCIDRValidation`、`testRuleCommandsAreValidatedAndQuoted`） | ✅ |
| 增删规则命令 | `FirewallCommands.rule(kind, action, port, transport, source, target:)`：ufw `allow/deny <port>/<proto>` 或 `proto … from <src> to any port <n>`；firewalld `--permanent --add-port=` 或 rich rule + `--reload`；nft `add rule <family> <table> <chain> …` 必须带读规则时得到的 `NFTTarget`（family/table/chain 过 `isValidNFTIdentifier`），解析不到目标时禁用增删而不是猜；`removeRule` 只接受本模块生成的 id（ufw 数字、`port:`/`rich:` 含完整 `rule ` 前缀、nft handle + `nftTarget`），其余拒绝 | `Firewall/FirewallCommands.swift` | `FirewallTests`（`testRemoveCommandsOnlyAcceptRuleIDSTheyBuilt`、`testRuleCommandsAreValidatedAndQuoted`） | ✅ |
| 防锁死 | `FirewallParser.sshPort(fromSSHConnection:)` 取 `$SSH_CONNECTION` 第 4 段；`FirewallGuard.risk(adding:)` / `risk(removing:)` → `safe / closesCurrentSSH(port:) / unknownCurrentPort`（拒绝 ssh 端口或删除 ssh 放行规则时拦住；未知端口如实告知） | `Firewall/FirewallParser.swift`（`FirewallGuard`） | `FirewallTests`（`testGuardAgainstCuttingTheCurrentSSHSession`、`testSSHPortFromSSHConnection`） | ✅ |
| 快照 + 不依赖 SSH 通道的 60 秒自动回滚 | `snapshot(kind, token)` 存当前规则到 `/tmp/tamio-fw-<token>.snap`；`armed(apply, undo, token, seconds: 60)` 把 undo 写入 `/tmp/tamio-fw-<token>.sh`，用 `setsid sh -c 'sleep 60; [ -f "$0" ] && sh "$0"; rm -f "$0"'` 后台定时，连接断了也会回滚；`confirm(token)` 删脚本即保留改动。token 白名单 `[A-Za-z0-9]{8,64}`；写快照与回滚脚本前 `umask 077`，同机其他用户读不到 | `Firewall/FirewallCommands.swift`、`Firewall/FirewallController.swift` | `FirewallTests`（`testArmedChangeSchedulesADetachedRollback`、`testAnUnconnectedShellAnswersUnknown`） | ✅ |
| 不自动配置免密 sudo | 所有命令以当前用户身份执行，不写 sudoers、不调用 sudo | 同上 | — | ✅ |
| 防火墙界面（规则列表、添加/删除、确认与回显） | iOS `FirewallView`：五态（加载 / 未知 / 未安装 / 无权限 / 失败 / 可用 + 类型）+ 规则三态（规则（可空）/ 未开启 / 读失败）；端口 / 来源地址校验后添加；删除或改动 SSH 端口先被 `FirewallGuard` 拦住（需要第二次点击才放行并说明风险）；能构造 undo 的改动走 60 秒倒计时 + 「Keep Changes」（`confirm(token)`），倒计时结束重新读取规则；nftables 无法构造 undo 时如实说明并直接执行 | `TamioMobile/Interface/ServerTools/FirewallView.swift` | 模块单测见 `FirewallTests`；iOS 编译 + `build-simulator` | ✅ |

## WP6 软件包管理（模块层已交付，UI 未接线）

| 项 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 自动识别 | `PackageCommands.detect`：apt-get+dpkg-query → `package:apt`，pacman → `package:pacman`，dnf+rpm → `package:dnf`，否则 `package:none`；`PackageManagerAvailability.available / missing / unknown` | `Packages/PackageCommands.swift`、`Packages/PackageParser.swift` | `PackageTests`（`testAvailability`） | ✅ |
| 已安装列表 | `dpkg-query -W -f='${Package}\t${Version}\t${Installed-Size}\n'`；`pacman -Q`；`rpm -qa --qf '%{NAME}\t%{VERSION}-%{RELEASE}\n'`（全部 `LC_ALL=C`）。读命令带状态哨兵（`packages-ok` + 输出 / `packages-error` + 工具原话），不再用 `2>/dev/null` 把失败洗成空列表：`PackageParser.parseProbe` → `PackageController.installed/upgradable` 失败返回 `nil` 并把原因记在 `lastError` | `Packages/PackageParser.swift`、`Packages/PackageCommands.swift`、`Packages/PackageController.swift` | `PackageTests`（`testInstalledListings`、`testProbeTellsSuccessFromFailure`） | ✅ |
| 可更新列表 | `apt list --upgradable`（当前版本取自 `[upgradable from: …]`；滤掉 `Listing...` 与 `E:` / `W:` / `N:` / `WARNING:` / `NOTE:` 噪声行）；`pacman -Qu`（去 `[ignored]`；退出码 1 且无输出 = 已是最新）；`dnf -q check-update`（退出码 100 视为有更新；去 `.arch`，遇到 `Obsoleting Packages` 停止；当前版本未知给 `nil` 不编造） | 同上 | `PackageTests`（`testUpgradableListings`、`testAPTUpgradableIgnoresToolNoise`） | ✅ |
| 包名白名单 | `PackageCommands.isValidPackageName`：非空、≤200、首字符字母或数字（**禁 `-` 开头**）、字符集 `[A-Za-z0-9+._-:@]`；任一名不合法整条命令拒绝 | `Packages/PackageCommands.swift` | `PackageTests`（`testPackageNamesAreWhitelisted`） | ✅ |
| 非交互执行 | 安装 / 卸载 / 全量升级：`DEBIAN_FRONTEND=noninteractive apt-get install -y`、`pacman -S --noconfirm`、`dnf -y install` 等；`refreshIndex`（apt `apt-get update`、dnf `makecache`，pacman 不给不安全的 `-Sy`） | 同上 | `PackageTests`（`testNonInteractiveCommands`） | ✅ |
| 需交互时切终端 | `PackageParser.needsTerminal` 识别 `[Y/n]`、`Do you want to continue`、`password for`、`a terminal is required…` 等提示，由调用方把手动命令交给终端而不是报成功 | `Packages/PackageParser.swift`、`Packages/PackageController.swift` | `PackageTests`（`testPromptsThatNeedTheTerminal`） | ✅ |
| 软件包界面（列表、搜索、安装 / 卸载 / 升级确认） | iOS `PackagesView`：已安装 / 可更新两个分页（区分加载 / 空 / 读取失败，失败显示 `lastError`）；客户端搜索过滤；按名字安装（`isValidPackageName` 校验）；卸载、全量升级先确认并列出受影响包；刷新索引；`needsTerminal` 时不报成功，给出命令并「Open in Terminal」交给终端 | `TamioMobile/Interface/ServerTools/PackagesView.swift` | 模块单测见 `PackageTests`；iOS 编译 + `build-simulator` | ✅ |
| 远程软件包搜索（`apt-cache search` / `pacman -Ss` / `dnf search`） | — | — | — | ❌（未做；当前搜索只过滤已安装 / 可更新列表） |

## 复审修复（F1–F7，分支 `feat/phase2-ops-3`）

- **F1 / F2**：`parseFirewalldRules` 读取 `rich rules:` 下独占一行的缩进续行（`rule …`），同时保留旧式同行写法；富规则 id 为完整 `rule family=…` 文本（含 `rule ` 前缀），`removeRule(.firewalld)` 直接消费解析出的 id，生成 `--remove-rich-rule='rule …'`。
- **F3 / F4**：`FirewallCommands.list(.nftables)` 改为 `LC_ALL=C nft -a list ruleset 2>&1`，解析 `# handle N` 作为删除 id、展示文本剥掉 `# handle N`；`parseNFTRules` 记录 `NFTTarget(family, table, chain)`，`rule`/`removeRule` 必须带上合法目标，解析不到时返回 `nil`（禁用增删），不再硬编码 `inet filter input`。
- **F5**：`ContainerParser.engineError` 不再把 `podman-docker` 的中性提示 `Emulate Docker CLI using podman…` 当作引擎错误。
- **F6**：软件包读命令改用 `packages-ok` / `packages-error` 哨兵（`PackageParser.parseProbe`），去掉 `2>/dev/null`；失败返回 `nil` 并写入 `PackageController.lastError`，不再伪装成 `[]`。
- **F7**：`parseAPTUpgradable` 过滤 `E:` / `W:` / `N:` / `WARNING:` / `NOTE:` 噪声行，并校验包名字符集。
- **F10 / F12**：ufw `Status: inactive`、firewalld 未运行 → 新状态 `FirewallRulesRead.inactive`；nft 空规则集 → `.rules([])`；认不出的输出 → `.failed(首行)`。写快照 / 回滚脚本的命令前缀 `umask 077`。

## 第三批交付摘要（分支 `feat/phase2-ops-3`）

- 复审 P2-2：`CronCommands.readCrontab` 单次往返同时输出内容与 `cksum:<n>`（`CronParser.parseCrontabRead` → `.content(text, checksum:)` / `.none(checksum:)`）；`CronCommands.write` 的比对改为此前读到的同一个校验和。
- 复审 P2-3：`ContainerParser.engineError(in:)` + `ContainerController.query`（错误 → `nil` 并记 `lastError`；`[]` 仅表示引擎回答了但没有容器）；`logs` 不改写容器自身输出。
- 新增 `Foundation/TamioModule/Sources/TamioModule/Firewall/`（`FirewallModels.swift`、`FirewallParser.swift` 含 `FirewallGuard`、`FirewallCommands.swift`、`FirewallController.swift`）与 `Packages/`（`PackageModels.swift`、`PackageParser.swift`、`PackageCommands.swift`、`PackageController.swift`）。
- 新增测试 `FirewallTests.swift`、`PackageTests.swift`；`CronTests`、`ContainerTests` 补相应用例。
- 未做（明确留到下一批 UI 批次）：防火墙 / 软件包 / Docker / 定时任务 / Services / 进程详情的双端界面与入口、双端 5 语种 `Localizable.xcstrings`；软件包搜索命令解析。

## 本轮交付摘要

- 新增 `Foundation/TamioModule/Sources/TamioModule/Processes/`（`ServerProcess.swift`、`ProcessCommands.swift`）与 `Systemd/`（`SystemdModels.swift`、`SystemdParser.swift`、`SystemdCommands.swift`、`SystemdController.swift`）。
- 新增测试 `ProcessListTests.swift`、`SystemdTests.swift`。
- macOS `MacProcessesTab`：改用共享解析（`ProcessListParser.listCommand`）、新增 Uptime 列、发信号前二次确认、信号走带 startTag 校验的命令并如实显示结果。
- 新增本地化 3 条（`PID %lld is no longer running`、`PID %lld now belongs to another process; nothing was sent`、`Could not signal PID %lld`）到双端 5 语种。

## 阶段二 iOS / iPadOS UI 接线（本批，阶段二收口）

范围：只做 `Application/TamioMobile` 与共享层 `Foundation/`；`Application/Tamio`（macOS）本批零改动。

- **入口**：服务器菜单（`ServersView` 的 `ServerMenuItems` / `ServerActions.openTools`）新增 `Server Tools`，以 `NavigationStack` 模态打开 `ServerToolsView`，列出六个工具：Services、Processes、Containers、Scheduled Jobs、Firewall、Packages。
- **共享连接**：`MonitorSession.withShell(_:)`（`Foundation/MachineStatusView`）把工作放到监控会话已有的 `workQueue` 上、用已认证的 warm shell 执行，不再另开连接；没有会话（未开启 Live Server Status）时显示 `No Live Status` 的说明而不是空白页。`ServerTools/OpsSupport.swift` 的 `opsWithShell` 负责等待会话就绪、确认连接已登录、把结果带回主线程。
- **三态**：每个工具都区分「问不到（未连接 / 失败）」「问到了是空的」「问到了有内容」；错误一律显示服务器 / 工具的原话（`OpsNotice` / `lastError`），不拿空列表冒充成功。
- **破坏性操作二次确认**：停止 / 重启 / 禁用服务、任意信号与 nice、删除或强删容器、删除定时任务、删除防火墙规则、卸载软件包、全量升级——全部先 `confirmationDialog` / `alert`。
- **防火墙回滚**：能构造 undo 的改动（ufw / firewalld 增删）先 `snapshot`，再 `armed(... seconds: 60)`；界面显示 60 秒倒计时与「Keep Changes」按钮（`confirm(token)` 即保留），倒计时结束自动重读规则并提示已回滚。
- **终端交接**：软件包操作输出命中 `PackageParser.needsTerminal` 时不当成功，给出要手动执行的命令并可直接 `openTerminalRunning` 打开终端。
- **本地化**：新增 179 条界面字符串，iOS `Localizable.xcstrings` 与 macOS `Localizable.xcstrings` 均补齐 `en` / `zh-Hans` / `zh-Hant` / `ja` / `ko` 五种语言（macOS 目录只是数据补齐，本批没有 macOS 代码改动）。
- **Xcode 工程**：9 个新文件已按现有 `TamioMobile.xcodeproj` 的 `PBXFileReference` / `PBXBuildFile` / `Sources` 结构登记进 `Interface/ServerTools` 分组（未使用 xcodegen）。
- **本地编译**：`ios-build Application/TamioMobile` 在 Linux 容器里只卡在 `actool` 读 `Tamio.icon`；改用同一套 linux-bin `xcodebuild`、`-destination 'generic/platform=iOS'`、`CODE_SIGNING_ALLOWED=NO ASSETCATALOG_COMPILER_APPICON_NAME=` 完成 device 编译 `** BUILD SUCCEEDED **`。远端由 `swift-tests` + `build-simulator` 验收（`build-macos` 按用户要求暂停自动触发，仅 `workflow_dispatch` 手动触发）。
- **已知限制**：六个工具依赖 Live Server Status 会话（`MonitorSession`）；进入容器终端、创建容器、Compose 起停、远程软件包搜索尚未做。

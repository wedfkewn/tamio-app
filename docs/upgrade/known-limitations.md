# 已知限制与真机必测清单（终版）

本文件汇总六阶段升级完成后仍存在的限制，以及**必须在真机上人工验证**的项目。
本轮开发环境是 Linux 容器：只有 Swift 6.4.4 与本地 `ios-build`（xcodebuild 封装），没有 iOS 模拟器 / 真机；
因此验收方式为「单元测试 + mock 夹具 + 本地 iOS 编译 + 云端 `swift-tests` / `build-simulator` 编译」，
**下面这些只能真机确认的行为没有在真机上跑过**。

## 1. 平台与构建

- **macOS 端冻结**：`Application/Tamio` 不再新增功能 / UI；仅保持原有代码可编译。`build-macos` 改为仅 `workflow_dispatch`，日常 CI 不跑。
- 本地化只维护 iOS 的 `Localizable.xcstrings`（`TamioMobile` 与 `TamioMobileWidgets` 两份），macOS 的 `Localizable.xcstrings` 不再更新。
- 本地 `ios-build` 需要 `XCODE_XCCONFIG_FILE=/tmp/noicon.xcconfig`（`ASSETCATALOG_COMPILER_APPICON_NAME = `）绕过 Linux 上 `actool` 读 `Tamio.icon` 的限制；带 `.icon` 的正式 `.ipa` 打包仍走云端。

## 2. 阶段一：SSH 核心能力

| 项 | 限制 |
|---|---|
| 隧道流量统计 | ❌ 未实现（数据通路在 ObjC `NSRemoteShell` 的转发类里，Linux 无 macOS 工具链验证）。 |
| iPad / macOS 分屏终端 | ❌ 仅评估，未实现（需改 `TamioTerminal` 表面管理）。 |
| 外接键盘 UIKeyCommand 发现 HUD | ❌ 未实现。 |
| Tmux 管理 | 模块层（解析 / 命令 / 控制器 + 单测）已交付；**iOS 界面未接线**（无 Tmux 会话浏览器页面）。 |
| 快捷命令参数模板 | `SnippetTemplate` 解析 / 渲染已交付并有单测；**填表交互界面未做**。 |
| 命令历史 | `CommandHistoryStore` 仅内存（不落盘）、`SecretPromptGate` 防密码；**历史检索面板界面未做**。 |
| 跳板机链路可视化 | 仅有 `JumpChainFormatter` 文案 + 环路检查；**拓扑可视化界面未做**。 |
| 指数退避重连 | 终端最多 3 次、隧道 3 次；退避有上限（见 `ReconnectPolicy`），不是无限重试。 |

## 3. 阶段二：服务器可视化运维

- 六个 Server Tools（Services / Processes / Containers / Scheduled Jobs / Firewall / Packages）**依赖 Live Server Status 的 `MonitorSession`**：未开启或会话未连接时显示 "No Live Status" 提示，工具不可用。
- 容器：进入容器终端（exec -it）、创建容器、Compose 起停未做（只读详情 / 启停 / 删除 / 日志 / 镜像 / 网络 / 卷）。
- 软件包：搜索只过滤「已安装 / 可更新」列表，**没有**远程序搜索命令（`apt-cache search` 等）。
- 软件包 / 防火墙 / systemd 等写操作要求登录用户本身有权限；**不会**自动配置免密 sudo；需要终端交互的包操作会 `needsTerminal` 切终端。
- 防火墙仅支持 UFW / firewalld / nftables；不认识的引擎 / 无权限 / 未运行（inactive）分别如实显示。
- 进程 nice / 任意信号、服务操作等都有二次确认；服务器不支持 `/proc` 等 Linux 语义时（如 macOS 主机）部分工具数据为空或不可用。
- 所有解析器用真机输出形状的 mock 夹具测试，**未在真实 Ubuntu / Arch / macOS 主机上逐个验证**。

## 4. 阶段三：监控增强

- CPU 温度依赖 Linux sysfs（`thermal_zone` / `hwmon`）；无传感器 / 虚拟机 / macOS 主机显示未知。
- GPU 温度只读 NVIDIA `temperature.gpu` 与 Linux DRM；其他驱动显示未知。
- SMART 仅 `smartctl -H` 整体判定，不读属性表 / 剩余寿命；需要 `smartctl` 且当前用户可读（无权限 → `noPermission`，未装 → `missing`，不伪造）。
- 历史保留 240 点 / 7 天（按成功采样计），JSON 文件，不写数据库。
- 阈值告警的**本地通知**只在 App 运行时每 10 s 轮询（见 §7）。
- 服务端持续采集方案只在 `phase-3-plan.md` 做了评估文档，**未实现**。

## 5. 阶段四：SFTP 增强

- **FileProvider Extension 未做**（需独立 Extension target、App Group 共享凭据与签名权限；只做了评估）。
- 上传续传依赖远端 `.tamio-part` 与账本；服务器踢掉 / 换服务器后部分续传可能按新上传处理。
- 压缩 / 解压支持 zip / tar.gz / tgz / tar.bz2 / tar.xz，依赖远端有对应工具（zip / tar / gzip / bzip2 / xz）。
- 媒体预览（图片 / PDF / 音视频 / Markdown）走下载到临时目录再展示：大文件需要等下载完成。
- 分享 / 拖拽 / 文件 App 导出在真机上的行为需按 §8 清单验证。

## 6. 阶段五：网络与 Tailscale

- **Mosh 不引入**（见 `phase-5-mosh-eval.md`：GPLv3、C++ 依赖、iOS 后台挂起、UDP 与 Ghostty 集成都限制）。
- DNS 查询用系统 `getaddrinfo`，不支持指定 DNS 服务器 / 任意记录类型（MX/TXT…）。
- TCP 端口测试只区分「连上 / 没有应答」，沙盒无法区分 refused 与 filtered。
- 自动选地址仅在打开多地址主机终端时与手动按钮触发；每个选择缓存 300 s。
- 远程网络信息 / Ping / Traceroute 依赖服务器有 `ip` 或 `ifconfig` / `netstat`、`ping`、`traceroute`；缺失时如实显示 stderr。
- Tailscale API 只读设备列表（Bearer token 存 Keychain），不改 ACL、不管理密钥或 subnet router；不实现 VPN 客户端。
- iOS 沙盒不能发 ICMP：Ping / Traceroute 是在服务器上执行的。

## 7. 阶段六：Apple 原生体验

- **Widget** 只读 App Group 快照，自己不会连服务器；快照在 App 存活时每 15 s 及回前台时更新（系统还会节流 Widget 时间线，实际刷新受 WidgetKit 调度影响）。
- Widget 快照只有 name、host:port、在线状态、百分比；离线 / 未采样时显示 `—` / Offline。
- **Live Activity**：只能在 App 前台由真实状态 `Activity.request`；App 挂起后不会继续刷新。没有使用任何音频 / 定位保活。
- **阈值本地通知**：只在 App 运行时轮询（iOS 不允许常驻），App 未运行不会推送；首次会请求通知授权。
- **Spotlight**：只索引本机上的主机名 / 地址 / 分组；App 重装或清空数据后由 domain 替换。
- **Handoff 不接入**（见 `phase-6-handoff-eval.md`）。
- **iPad 多窗口**：已开启 `UIApplicationSupportsMultipleScenes`（生成 manifest 已验证）；SwiftUI `WindowGroup` 多窗口共享全局导航与弹窗状态（`TamioStore` / `ServerActions` / 终端与 SFTP 管理器都是单例），打开详情、Server Tools、SFTP 或确认弹层可能出现在另一个窗口或相互覆盖；分屏 / Stage Manager 下的窗口布局与状态隔离需真机确认。
- App Intents 中 `GetServerStatusIntent` 只在 `LiveStatusCenter` 已有会话数据时返回数字，否则返回「暂无实时状态」文案。
- Widget / Live Activity 的 App Group（`group.sb.moe.tamio`）需要正确签名与 provisioning；本地 Linux 编译未做签名验证。

## 8. 真机必测清单

> 环境：至少一台 iPhone（iOS 17+）与一台 iPad（iPadOS 17+），同一 Apple ID；一台 Linux SSH 主机（Ubuntu 或 Arch）与一台 macOS SSH 主机（可选）。

### A. 基础与升级路径
- [ ] 从 v0.10.2 覆盖安装 → 数据不丢、可正常启动；新 entitlement（App Group）签名成功。
- [ ] 首次打开各页面无崩溃；深浅色 / 横竖屏 / iPad 分屏布局正常。

### B. 阶段一 / 二：连接与运维
- [ ] 飞行模式切换 Wi‑Fi / 蜂窝：终端自动重连（退避 + 抖动）。
- [ ] Server Tools：开启 Live Server Status 后六个工具都能加载；未开启时显示引导文案。
- [ ] systemd：start / stop / restart / enable / disable 与 journal 过滤。
- [ ] 进程：任意信号（二次确认）、nice、进程树、运行时间。
- [ ] Docker / Podman：列表、启停、删除确认、日志、详情。
- [ ] 定时任务：crontab 编辑（带冲突检测）、下次执行时间（服务器时区）、timer 列表。
- [ ] 防火墙：inactive / noPermission 显示；修改时 60 s 倒计时，点「保留」成功；不点时自动回滚。
- [ ] 软件包：列表、搜索过滤、升级、卸载确认、needsTerminal 切终端。

### C. 阶段三：监控
- [ ] 温度 / 频率 / GPU 温度 / 在线用户 / SMART / 硬件卡片在 Linux 主机有数据，无传感器主机显示 `—`。
- [ ] 历史趋势重启 App 后仍在（JSON 落盘）。
- [ ] 阈值告警 banner + 总览卡 + 本地通知（首次授权）。

### D. 阶段四：SFTP
- [ ] 大文件上传中断 → 恢复 → 从已传字节续传；暂停 / 恢复。
- [ ] 远程搜索 / 收藏夹 / chmod / chown / 压缩 / 解压。
- [ ] 图片 / PDF / 音视频 / Markdown 预览；分享；拖拽。
- [ ] 编辑器 .bak 备份、查找替换；保存失败时不提示成功。

### E. 阶段五：网络与 Tailscale
- [ ] 多地址：公网 / 局域网 / Tailscale；自动选最快地址。
- [ ] Tailscale token 存 Keychain → 设备列表 → 导入主机。
- [ ] DNS / TCP 端口 / 延迟图表 / SSH 诊断四步（同一 Target 地址）/ 本机 + 远程网络信息 / 远程 ping、traceroute。
- [ ] 本机网络权限弹窗文案（NSLocalNetworkUsageDescription）。

### F. 阶段六：Apple 原生
- [ ] 添加「服务器状态」小组件（小 / 中 / 锁屏）→ 显示在线状态与 CPU / 内存 / 磁盘 → 点击直达服务器详情。
- [ ] 传输 / 批量命令 / 防火墙倒计时 / 软件包操作的 Live Activity 出现在锁屏与灵动岛，结束自动收起。
- [ ] Siri / 快捷指令：Run Favorite Snippet、Get Server Status、Open Remote Directory。
- [ ] Spotlight 搜服务器名 → 点结果打开详情。
- [ ] 传输完成 / 阈值告警的本地通知（App 非前台）。
- [ ] iPad 多窗口（Stage Manager / 分屏）打开两个窗口：确认全局导航与弹窗共享行为（详情 / Server Tools / SFTP 弹层只出现一次且可关闭），窗口尺寸与旋转正常。
- [ ] 深链 `tamio://server/<id>/detail`、`.../files?path=/tmp` 正常打开。

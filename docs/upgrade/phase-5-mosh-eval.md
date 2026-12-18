# Mosh 支持独立技术评估（阶段五）

结论：**本阶段不集成 Mosh**。现有 SSH + 终端（Ghostty）继续作为唯一连接方式，
断线恢复继续由阶段一的自动重连与可选的 Tmux 持久化会话承担。
本文件记录评估依据，供后续条件变化时复查。

## 1. Mosh 是什么、需要什么

Mosh（Mobile Shell）由两部分组成：

- `mosh-server`：装在远程主机上，由一次 SSH 引导启动，随后在 UDP 端口（60001–61000 范围）上
  运行状态同步协议（SSP）。
- `mosh-client`：本地 C++ 程序，独占终端（raw 模式、`termios`、`ioctl(TIOCGWINSZ)`、
  `select`/`poll` 读标准输入）并直接收发 UDP。

它的「漫游」和「断线恢复」能力来自客户端持续在本地保存终端屏幕状态、通过 UDP 重传差异。
这要求客户端进程在会话期间一直存活并且网络可达。

## 2. 编译与依赖评估

| 项 | 结论 |
|---|---|
| 语言 / 构建 | C++14，autotools（autoconf/automake）与 `protobuf` 代码生成 |
| 依赖 | protobuf（+ protoc）、ncurses、zlib、OpenSSL/libcrypto；iOS 还需自备所有这些库的 arm64 + 模拟器 slice |
| 现有仓库 | 无任何 C++ 依赖构建链（仓库是 Swift / SwiftUI / Ghostty + 少量 C 的 Ghostty 子模块）；没有现成的 iOS 交叉编译脚本 |
| 体积 / 维护 | 至少新增 3 个第三方库的静态构建产物与一个 C++ 目标；升级 Xcode / SDK 时需持续维护 |
| 许可证 | **GPLv3**（mosh 整个项目）。Tamio 是闭源商业许可（EULA）；把 GPLv3 代码链接进 App 会触发 GPLv3 的传染性条款，与现有许可证不兼容。仅此一条即足以否定「直接打包 mosh-client」的方案 |

结论：即便网络层可行，**GPLv3 与现有 EULA 冲突**、依赖面与构建成本也远超收益。
（另：不存在可维护的、许可证兼容的 Swift 版 Mosh 客户端实现，自己重写 SSP 属于重造协议栈，不在本阶段范围。）

## 3. UDP 通信与 iOS 沙盒

- iOS 允许 App 发起 UDP 连接（`NWConnection` / BSD socket），这一点本身不是障碍。
- 但 Mosh 需要**持续可用**的 UDP 通道，且服务器要在 60000–61000 开放 UDP 端口。
  许多企业 / 校园网络与运营商 NAT 会丢弃长寿命 UDP 流。
- iOS 14+ 访问本地网络（局域网主机）需要 `NSLocalNetworkUsageDescription` 权限提示；
  Tailscale 地址是 CGNAT 地址，不算本地网络，但最终仍受系统网络策略约束。
- Mosh 的首次引导仍要 SSH；SSH 里不能执行命令（如受限制的 `ForceCommand`）时 mosh 无法启动。
- Mosh 的加密（AES-OCB）依赖引导时从 SSH 会话传来的密钥；密钥管理本身不比现有 SSH 简单。

## 4. iOS 后台生命周期（关键否决点）

- iOS App 进入后台后通常只有几秒（约 5–30 秒，视系统）的执行时间，随后被挂起；
  UDP socket 也会被挂起，SSP 的「漫游」无从谈起。
- 合规的常驻后台方式只有：VoIP（已被 Apple 明确禁止非 VoIP 用途）、位置、音频等特定 mode，
  以及受限制的 `BGProcessingTask` / `BGAppRefreshTask`（系统调度，非实时）。
  用户原话也要求「不使用虚假音频播放等方式强制保活」。
- 因此 Mosh 的核心价值（App 在后台时连接仍存活、切换网络后无缝接续）在 iOS 上**本来就不成立**；
  前台时的断线恢复现有 SSH 重连 + Tmux 已能覆盖。
- 官方 mosh 的 iOS 生态（如 Blink Shell 的 mosh 支持）同样受此限制，只是把 mosh-client 编进了 App；
  其许可证（GPLv3）与闭源 App 的兼容性另说。

## 5. Ghostty 集成兼容性

- Ghostty 的终端表面（surface）持有 PTY：它把子进程的输出渲染成网格。
  目前的 iOS 集成（`TamioTerminal`）是「SSH 通道 → Ghostty surface」的直连数据流。
- 若走 mosh：需要把 `mosh-client` 作为一个本地子进程挂到 Ghostty 的 PTY 上，通过环境变量
  `MOSH_KEY` / `MOSH_IP` 启动。这要求：
  1. mosh-client 二进制被打进 App（见 §2 的 GPLv3 与依赖问题）；
  2. iOS 允许 `posix_spawn` 该二进制（App bundle 内可执行文件可以，但 1 不成立）；
  3. Ghostty 需要支持挂载本地子进程 PTY 的模式（当前 iOS 集成没有这个入口）。
- 替代方案是让 Swift 直接实现 SSP 并把字节流喂给 Ghostty surface——即「自己写一个 mosh 客户端」，
  规模与风险（协议正确性、UDP 重传、加密）都不适合本阶段。

## 6. 结论与后续条件

**本阶段不引入 Mosh**；作为可选连接模式也不做。现状能力：

- 断线自动重连（指数退避 + 抖动）、网络切换检测（`NetworkPathWatcher`）；
- Tmux 管理（新建/重命名/关闭/重连，普通 SSH 与持久化会话两种模式）——它是 iOS 上更现实的
  「会话级持久化」方案，不依赖 UDP，也无需 GPLv3 代码。

若未来满足全部以下条件，可重新评估：
1. Mosh 或其客户端库的许可证变化 / 获得可兼容的授权；
2. 有可维护的 iOS arm64 + 模拟器构建产物，依赖能随 Xcode 版本自动更新；
3. Ghostty iOS 集成提供本地子进程 PTY 挂载入口；
4. 产品接受「仅前台可用」的 Mosh（那它相对 SSH 的收益有限，需要重新论证）。

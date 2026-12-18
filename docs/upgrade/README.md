# Tamio 功能完善与原生体验升级 — 文档索引

本目录记录「Tamio 功能完善与原生体验升级」的审计结论、分阶段实施计划与验收记录。

## 基线

| 项 | 值 |
|---|---|
| 开发与发布主线 | `https://github.com/wedfkewn/tamio-app`（`origin`），`main` @ `3933b8f`（阶段一～五已合入；阶段六在 `feat/phase6-native`，v0.10.2 之后） |
| 上游仓库 | `https://github.com/zxfccmm4/tamio`（remote `upstream`） |
| 参考仓库 | `https://github.com/lollipopkit/ServerBox`（**AGPL**，只做只读功能对照，不复制源代码、不引入 Flutter） |
| 技术栈约束 | Swift 6 / SwiftUI / Ghostty 终端；Swift Concurrency（actor / `@MainActor` / 结构化取消） |
| AI 约束 | **不新增** AI Agent、模型调用、AI 对话功能；现有 `TamioAssistant` / `AssistantKit` / MCP 模块**保留现状，不再投入** |
| 验收环境 | 本地 Linux 容器（无 Xcode）：`ios-build Application/TamioMobile` 做 iOS 编译快检（每 3 次清缓存）；本地跑不了的 `swift-tests` / 完整 `build-simulator` 才推 GitHub Actions（`build-macos` 仅 `workflow_dispatch`） |
| 平台重心（2026-12-18 调整） | 后续增量开发（阶段二～六的新功能、UI 接线、交互打磨、5 语种本地化）**聚焦 iOS / iPadOS**（`Application/TamioMobile`）与共享层 `Foundation/`；**停止** macOS 端（`Application/Tamio`）的新功能与 UI 投入，macOS 仅保持原有代码可编译（`build-macos` 不破），也不做 macOS 专属能力（如 macOS 应用锁） |

## 文档

- [`feature-matrix.md`](feature-matrix.md)：**终版**四分类功能对照表（六阶段交付后：✅ 已完整实现 / 🟡 部分实现 / ⬜ 尚未实现 / ⛔ 受系统限制）。
- [`phase-1-plan.md`](phase-1-plan.md)：第一阶段（SSH 核心能力增强）实施计划与逐项交付记录。
- [`phase-2-plan.md`](phase-2-plan.md)：第二阶段（服务器可视化运维）实施计划与逐项交付记录。
- [`phase-3-plan.md`](phase-3-plan.md)：第三阶段（服务器监控增强）实施计划与逐项交付记录。
- [`phase-4-plan.md`](phase-4-plan.md)：第四阶段（SFTP 文件管理增强）实施计划与逐项交付记录。
- [`phase-5-plan.md`](phase-5-plan.md)：第五阶段（网络与 Tailscale）实施计划与逐项交付记录。
- [`phase-5-mosh-eval.md`](phase-5-mosh-eval.md)：Mosh 支持独立技术评估（结论：不引入）。
- [`phase-6-plan.md`](phase-6-plan.md)：第六阶段（Apple 原生体验与五大入口收口）实施计划与逐项交付记录。
- [`phase-6-handoff-eval.md`](phase-6-handoff-eval.md)：Handoff 跨设备接续能力评估（结论：本期不接入）。
- [`architecture.md`](architecture.md)：六阶段升级后的架构说明。
- [`known-limitations.md`](known-limitations.md)：已知限制与真机必测清单（终版）。
- [`../upstream-sync.md`](../upstream-sync.md)：上游同步机制（变更检测工作流、测试分支、冲突报告）。
- [`../custom-features.md`](../custom-features.md)：自定义功能清单（合并上游时逐项核对，防止功能丢失）。

## 约束（每个阶段都适用）

1. 每个阶段严格执行：审计现有代码 → 输出实现计划 → 编写真实功能 → 单测 / mock 测试 → CI 编译验证 → 修复 → 独立 Git commit → 更新文档。
2. 不搭建空页面、不用 TODO 代替核心功能、不伪造测试结果、不删除已有功能来换取编译通过。
3. 所有远程命令参数做校验与 shell 转义，防止命令注入；不自动配置免密 `sudo`。
4. 私钥、密码、令牌只经 Keychain / 既有加密存储，不写入日志或仓库。
5. 缺失的监控数据展示为"不支持 / 未知"，不伪造。
6. 尽量以独立模块实现，减少对上游核心代码的侵入。
7. 平台范围：iOS / iPadOS 优先（iPhone 与 iPad 自适应布局）；新增代码不得破坏 macOS 端既有编译。阶段二起只做 iOS / iPadOS + `Foundation/`；**后续增量开发聚焦 iOS / iPadOS，macOS 仅保持原有代码可编译**。

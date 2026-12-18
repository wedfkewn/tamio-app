# 上游同步机制（zxfccmm4/tamio → wedfkewn/tamio-app）

Tamio 上游（`https://github.com/zxfccmm4/tamio`）可能持续更新。本仓库以「**只检测、不自动合并**」为原则维护上游同步：

## 远端

| remote | 地址 | 用途 |
|---|---|---|
| `origin` | `https://github.com/wedfkewn/tamio-app` | 开发与发布主线 |
| `upstream` | `https://github.com/zxfccmm4/tamio` | 只读上游，用于对比与同步 |

本地配置：`git remote add upstream https://github.com/zxfccmm4/tamio.git`。

## 自动变更检测

`.github/workflows/upstream-sync-check.yml`：

- 触发：每周一 03:00 UTC 定时 + `workflow_dispatch` 手动。
- 动作：fetch `upstream/main` → 统计 `main` 落后/领先提交数 → 生成变更报告（提交列表、变更文件、`git merge-tree` 冲突预判）→ 有落后时创建（或追加评论到）一个 `Upstream sync: …` issue。
- 权限：`contents: read`、`issues: write`。**不推送、不合并、不覆盖 `main`**。

## 手工同步流程（上游更新先进入测试分支）

```bash
git fetch upstream
git switch main && git pull --ff-only
git switch -c sync/upstream-$(date +%Y%m%d)
git merge --no-ff upstream/main          # 冲突在这里解决
# 对照 docs/custom-features.md 逐项核对自定义功能是否被覆盖
git push origin HEAD                      # 触发 swift-tests + build-simulator
```

1. CI 全绿后，提 PR 到 `main`，由人（或审查 bot）确认后合并。**未验证的同步分支不得合并到 `main`。**
2. 合并后更新 `docs/custom-features.md`（如有新增自定义功能）并在 CHANGELOG 的 Unreleased 中记录上游版本。

## 自定义功能清单

见 [`docs/custom-features.md`](custom-features.md)。上游合并前逐项核对；合并后可用该清单做回归抽查。

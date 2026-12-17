## 2026-12-17 19:04 | 主分支 macOS SDK 检查使用 Mac Studio

### 用户诉求

[主分支检查](https://github.com/CherryHQ/cherry-computer-use/actions/runs/50034256990/job/154239722060)因 GitHub 托管 macOS ARM64 容量不足未能开始。将 sdk-check 的主分支 macOS 任务切换到自托管 Mac Studio。

### 变更与验证

- 仅本仓库主分支推送和主分支手动运行使用发布机的标签，并在检出前检查机器名。PR 和其他分支继续使用托管机器。运行器组授权见 [CI/CD 说明](../../../CICD.md)。
- 用 Actions 表达式求值器验证 54 种调度组合和机器名检查。Action 固定 SHA 和仓库卫生检查通过。actionlint 与主分支同样只报告三处既有的 ubuntu-26.04 未知标签。
- 合并后需确认组织运行器组允许该工作流，并在主分支检查实际调度和测试结果。

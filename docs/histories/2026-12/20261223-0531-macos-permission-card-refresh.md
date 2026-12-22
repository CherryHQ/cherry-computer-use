## [2026-12-23 05:31] | Task: 避免 macOS 权限引导页重复创建卡片

### 🤖 Execution Context
* **Agent ID**: Codex
* **Base Model**: GPT-6.3 Astra
* **Runtime**: macOS arm64

### 📥 User Query
> 修复权限引导窗口长时间运行时的内存增长。

### 🛠 Changes Overview
保留权限轮询。仅在授权、申请、引导占位或重启提示的展示状态变化时重建卡片。增加相同引导状态下卡片保持挂载的回归测试。

### 🧠 Design Intent (Why)
每次轮询都重新挂载控件会累积 AppKit 键值依赖。重启提示依赖经过的时间，因此每次仍需重新计算展示状态。隔离测试中，连续刷新 1000 次新增的 NSKeyValueDependency 从 6000 个降为 0 个。

### 📁 Files Modified
- `apps/OpenComputerUse/Sources/OpenComputerUse/PermissionOnboardingApp.swift`
- `apps/OpenComputerUse/Tests/OpenComputerUseTests/PermissionOnboardingTests.swift`
- `.changeset/macos-permission-card-refresh.md`

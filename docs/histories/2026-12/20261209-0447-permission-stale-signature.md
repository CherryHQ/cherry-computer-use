## [2026-12-09 04:47] | Task: 把「授权失效」从「未授权」里区分出来并支持一键修复

### 🤖 Execution Context
* **Agent ID**: `阿澄 (Cherry Studio Agent)`
* **Base Model**: `DeepSeek V4.1 Flash`
* **Runtime**: `Cherry Studio Agent, macOS automation REPL + 本地 Swift 工具链`

### 📥 User Query
> 更新之后辅助功能怎么授权都失败，系统设置里的开关明明是开的，反复重启 App 也没用；能不能写代码把这个问题解决掉。

### 🛠 Changes Overview
**Scope:** `OpenComputerUseKit`、`apps/OpenComputerUse`

**Key Actions:**
- **新增 `PermissionAuthorizationState`**：把权限状态拆成 `granted` / `missing` / `staleSignature`，`staleSignature` 表示系统里仍有一条授权记录，但它绑定的是另一次签名身份。
- **新增 `PermissionIdentity` 与 `PermissionIdentityLedger`**：从运行中的二进制读取 identifier、Team ID 与 designated requirement，并在授权可用时把该身份记到应用支持目录，供后续比对。不读取也不修改 TCC 数据库。
- **诊断输出升级**：`PermissionDiagnostics` 增加 `accessibilityState` / `screenCaptureState` / `hasStaleAuthorization`，`jsonText()` 与 `summary` 直接给出 `stale-signature`，`doctor` 不再把它显示成 `missing`。
- **SDK 能力列表**：未授权且命中失效记录时返回 `PERMISSION_STALE_SIGNATURE`，替代笼统的 `PERMISSION_REQUIRED`，并说明重启/切换开关无效。
- **新增 `PermissionRepair`**：按 bundle identifier 执行 `tccutil reset`、清掉记录的身份、再重新请求系统提示；只处理 bundle identifier 类型的 client，path 类型明确列为已知局限。
- **引导卡片**：失效授权显示独立文案与 `Fix` 按钮，避免用户继续在系统设置里白勾；修复路径不触发 relaunch 提示，因为重启对失效记录无效。
- **单测**：覆盖团队成员变更、ad-hoc 重建、相同构建被撤销授权、签名不可读时回退到 `missing`、账本读写与清理、诊断文案与 JSON 字段。

### 🧠 Design Intent (Why)
TCC 的授权记录里存着签发时的 designated requirement，签名主体一变就再也匹配不上当前二进制，但系统不会删掉那条记录，开关也保持打开。对用户来说，唯一可见的现象是「授权成功、功能不可用、重启无效」，而所有既有诊断都只会说 `missing`，把排查引向错误方向。

判定这种状态有两个难点：读取 TCC 数据库需要完全磁盘访问权限，产品不应依赖；而失效与撤销在系统层面完全同形。用「上一次真正可用的签名身份」做基准回避了这两个问题：授权可用时记录身份，之后运行态为 false 且身份不一致，就只可能是记录已经作废。代价是第一次运行（还没有基准）时无法判定失效，此时安全地回退到 `missing`。

### 📁 Files Modified
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/PermissionAuthorization.swift`（新增）
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/PermissionRepair.swift`（新增）
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/Permissions.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/SDKDesktop.swift`
- `apps/OpenComputerUse/Sources/OpenComputerUse/PermissionOnboardingApp.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/PermissionAuthorizationTests.swift`（新增）
- `docs/ARCHITECTURE.md`
- `docs/design-docs/computer-use-runtime.md`

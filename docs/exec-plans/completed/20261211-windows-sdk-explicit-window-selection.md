# Windows SDK 显式选窗

## 范围与约束

在同一个 PR 中交付 Windows 默认选窗、`listWindows` 及 `getAppState({ windowId })`。应用发现、列窗和观察复用 Win32 候选过滤，保持 macOS 既有显式观察接口和 Linux 能力边界。

## 验证与风险

1. 验证候选过滤、默认选择、显式选择及失效窗口拒绝。
2. 验证一个应用会话切换窗口时，快照、元素及动作回读绑定到实际窗口。
3. 在 Windows CI 的真实双窗口 fixture 验证选窗和动作，记录真实 Explorer 的验收状态。

窗口 ID 受应用会话约束。协议不暴露原生 HWND。动作回读使用原窗口 ID，防止目标消失时回读到另一窗口。

## 实现结果

- SDK 列窗、默认候选和指定窗口共用可见顶层窗口及尺寸过滤。
- Windows 应用 ID 按进程实例和应用身份计算，默认窗口变化时无需重新打开应用会话。
- PowerShell 候选回归、Go 动作回读回归和 SDK 客户端选窗回归通过。
- 双窗口桌面用例已接入既有 Windows CI。Windows 11 Explorer 实机验收仍待执行。

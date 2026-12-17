# 2026-12-17 macOS 窗口观察耗时

用户希望定位 Cherry 与 MiniMax Code、DSH 的读取耗时差异并优化。范围见[执行计划](../../exec-plans/completed/macos-ax-observation-cost.md)。

## 原因和改动

- 在 0.3.0 的完整读取与定向查询混合采样中，约 57% 的观察栈样本停在页面通道探测进程的退出等待，约 24% 在完整权限诊断。单独关闭 CDP 探测后，完整读取中位耗时从 114.3 ms 降到 42.1 ms。
- WebCDPInput.swift 保持 CDP 发现启用。先读完标准输出，再等待进程退出通知并核对退出状态，避免轮询运行循环。
- Permissions.swift 和 AccessibilitySnapshot.swift 每次实时检查辅助功能，成功后跳过持久授权查询和录屏诊断。保留原来的授权回退、截图权限和输入前检查。
- 复测发现已指定窗口时仍在枚举整个桌面。优先查目标 ID，缺失时仍枚举全部窗口以覆盖其他 Space。保留 ID、所属进程及窗口几何校验。

## 验证

- macOS 26.5 arm64，同一合成 AppKit 窗口。基线 a6c94d1 和改动后的 Swift Release 原生库按原版、改版、改版、原版交替测量，各轮预热 3 次并采样 36 次，逐次校验全部 24 行。未包含独立应用包、JS 传输或 Electron。
- getAppState 的 P50 / P95 从 117.1 / 133.5 ms 降到 20.3 / 32.3 ms。query 查询全部按钮从 112.6 / 138.8 ms 降到 16.4 / 26.5 ms。各测试均未请求截图，未关闭 CDP。
- OpenComputerUseKitTests.swift 新增持久授权按需查询和单窗查询回退覆盖。WebCDPInputTests.swift 验证运行中和已退出进程的探测。Swift 定向测试 57 项通过、1 项跳过。全套 605 项中 19 项跳过，1 个窗口遮挡测试失败。该测试使用固定窗口编号并读取真实窗口层级，未修改的基线同样有 3 条断言失败。未实测跨 Space。仓库文档与卫生检查通过。

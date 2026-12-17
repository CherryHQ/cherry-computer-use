## [2026-12-17 17:41] | Windows 和 Linux 滑块与页面拖放

### 执行环境

Codex，GPT-6。Windows x64 和 WSL2 Ubuntu 22.04 x64，Linux 使用独立 D-Bus、Xvfb、Openbox 会话。Electron 45.2.2。基线为 `a6c94d1`。

### 用户需求

移植 [#46](https://github.com/CherryHQ/cherry-computer-use/pull/46) 的滑块和 HTML 拖放优化，比较 CUA-Bench 前后效果。

### 改动及原因

- `apps/OpenComputerUseWindows/runtime.ps1` 通过目标 HWND 的 UIA 子树查找唯一可用滑块。仅允许同进程 Chromium 渲染子窗口处理验证过的滑块，保留普通拖拽轨迹。
- `apps/OpenComputerUseLinux/internal/desktop` 对 AT-SPI 节点重新验证。X11 与直接 Wayland 指针路径对同一滑块仅移动一次。合成器辅助路径不变。
- 两端的 `sdk.go` 和共享 `packages/runtime-go/page_drag.go`、`webcdp` 将页面与截图绑定。仅使用已有回环 CDP 端点，检查浏览器 PID、窗口、唯一页面、URL 和 CSS 视口。拖放事件使用 Chromium 自己拦截的数据。异常时尝试取消和释放，禁止在另一通道补发。
- Windows 的 `sdk.ps1` 复核目标与窗口边界。Windows 实测改变 URL、增加第二页或把缩放从 100% 改为 150%，三次均返回 `STALE_SNAPSHOT`，页面收到的 mousedown 事件为零。

### 测量方法

使用 [CUA-Bench Basic 固定版本](https://github.com/trycua/cua/tree/6762bcf63b616c6de86ab7b2309686150913105b/libs/cua-bench/datasets/cua-bench-basic) 的两个任务。自建 Electron 宿主加载原始 HTML 和 Tailwind CSS，滑块窗口 500×300，分类拖放窗口 600×500，按任务顺序每例加载新页面并新建 SDK 客户端。固定动作按页面元素位置计算，滑块从中心拖到宽度的 25%、50%、75%、10%、90%，分类任务将各物品从中心拖到对应框中心。通过 SDK `getAppState` 和一次 `perform` 发送动作。等待 350 ms 后读取页面状态，运行原始 Python `evaluate` 函数，滑块容差 ±2。没有使用模型或完整基准虚拟机。每组 5 例，耗时为 `perform` 中位数，单位毫秒，不含观察和评分等待。

| 平台 | 宿主提供 CDP | 滑块得分 | 滑块耗时 | HTML 得分 | HTML 耗时 |
|---|---|---|---|---|---|
| Windows | 否 | 1 → 5 | 862 → 1033 | 0 → 0 | 874 → 907 |
| Windows | 是 | 1 → 5 | 843 → 816 | 0 → 5 | 836 → 1075 |
| Linux X11 | 否 | 5 → 5 | 311 → 55 | 0 → 5 | 310 → 312 |
| Linux X11 | 是 | 5 → 5 | 306 → 22 | 0 → 5 | 307 → 216 |

### 解读和限制

- Windows 基线均在按下前被拒绝，滑块唯一得分来自初值 50。成功动作与拒绝耗时不能用来计算提速。关闭 CDP 时，Windows 原生 HTML 拖放仍然不支持该宿主。
- 两端最终滑块读数均为 24、50、76、8、92。Linux 同一 X11 会话追加一次前后对照，原生滑块 315 → 48 ms，CDP 滑块 308 → 17 ms，CDP HTML 拖放 308 → 203 ms，得分变化相同。
- Linux 原生 HTML 拖放在最终两轮都达到 5/5，但中间构建也出现过 0/5。普通拖放仍走 12 步轨迹，未确认差异原因。不要把这项变化归因于 CDP 或认为它在所有桌面都稳定。
- 无实机 Wayland 数据。未测多显示器、后台遮挡、其他应用、完整基准或模型能力。测试宿主显式选择是否提供本地调试端口，运行时不启用调试。

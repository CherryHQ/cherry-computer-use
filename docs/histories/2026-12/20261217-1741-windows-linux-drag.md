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
- 下方另列 WSL2 Wayland 结果。未测多显示器、后台遮挡、其他应用、完整基准或模型能力。测试宿主显式选择是否提供本地调试端口，运行时不启用调试。

### Wayland 追加验证和修复

用户要求在 WSL2 中安装 Sway 与 Hyprland，复测两个拖拽任务。使用独立 Ubuntu 用户空间、Sway 1.11 和 Hyprland 0.53.3，Electron 强制 `--ozone-platform=wayland`，不启动 XWayland。每组使用相同的 Rust helper（从仓库锁定的依赖构建），保持前述固定动作和原始评分器。Hyprland 在 labwc 内启动，使用 vgem 和软件渲染。测试环境通过适配 GBM 分配使用 vgem 主节点，未修改应用的渲染后端。两端均使用 1024×768 的无头输出，窗口浮动。在 Hyprland 中通过合成器调整窗口，等待窗口与内容尺寸一致再取坐标。

对照顺序为原始基线 `a6c94d1`、首次跨平台优化 `9d48398`、本次修复。每项 5 例，表中耗时为毫秒。提供本地调试端口时，原始基线依然通过原生指针执行拖拽。

| 合成器 | 宿主提供 CDP | 滑块得分 | 滑块耗时 | HTML 得分 | HTML 耗时 |
|---|---|---|---|---|---|
| Sway | 否 | 5 → 5 → 5 | 311 → 312 → 210 | 2 → 5 → 4 | 313 → 312 → 312 |
| Sway | 是 | 5 → 5 → 5 | 312 → 21 → 25 | 5 → 5 → 5 | 312 → 190 → 192 |
| Hyprland | 否 | 5 → 5 → 5 | 347 → 316 → 212 | 4 → 5 → 5 | 322 → 321 → 319 |
| Hyprland | 是 | 5 → 5 → 5 | 314 → 15 → 16 | 5 → 5 → 5 | 320 → 202 → 213 |

原生滑块此前一直走完整轨迹。合成器的布局坐标与 AT-SPI 返回的应用内坐标不同。例如 Sway 报告内容区域为 (262, 234, 500, 300)，AT-SPI 窗口包含阴影，为 (0, 0, 532, 342)，文档位于 (16, 10, 500, 300)。现在两个端点使用同一个窗口矩形，只有尺寸吻合的窗口或祖先文档可用作坐标参考。执行前重新检查滑块与参考区域。无法确定时保留普通拖拽。每例新建客户端，原生耗时包含首次创建虚拟指针时保留的 200 ms 等待。

Linux Go 测试及 Sway、Hyprland 上的 `TestWlrootsVirtualKeyboard`、`TestWlrootsPointerAndCapture` 均通过。原生 HTML 拖放有波动，单轮 5 例不能证明稳定性。另一次使用 labwc 提供的嵌套输出时，Hyprland 的页面手势出现 5 秒超时，滑块值虽改变但调用报错。此环境问题与表中使用 Hyprland 自身无头输出的结果分开记录，未放宽超时或自动重试。没有测试物理显示器或多屏缩放。

Windows 指针路由测试现在同时加载 Send-Drag 和 Test-SliderDrag。在没有 UIA 的 Win32 模型中验证普通拖拽仍发送 15 条事件，且始终发往起始子窗口。完整 windows-runtime.test.ps1 本地通过。

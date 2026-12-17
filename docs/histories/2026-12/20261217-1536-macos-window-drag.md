# 2026-12-17 macOS 后台窗口拖拽

在公开 GUI 任务的非激活窗口中，只按 PID 投递拖拽时页面没有收到鼠标按下事件。按[执行计划](../../exec-plans/completed/macos-window-drag.md)修复后台窗口路由，并区分事件派发和应用实际接受。

## 机制与边界

- ComputerUseService 将快照中的目标窗口 ID 和窗口边界一起交给 InputSimulation。已有窗口路由可用时，SkyClickDispatcher 为同一拖动序列填写目标 PID、窗口号、窗口内坐标和事件组。全局路径不变，后台失败不会自动切换到全局输入。
- 按下前预先准备各段移动和对应的释放事件，每段派发前复查会话。中途取消时在最后派发的位置释放一次，避免使用尚未到达的终点。
- 窗口路由依赖系统能力。应用可以忽略事件，拖放会话开始也不保证目标接收。调用方应核对最终状态。

## 验证

- macOS 26.5 arm64，Swift Release 定向运行 DragReleaseTests、SkyClick 和 SDKFeatureTests，28 项通过，1 项未启用的 Chrome 实机测试跳过。新增用例确认取消时按下、移动和释放属于同一窗口，释放坐标与最后一次移动一致。
- 在本地 Electron 45.2.2 的非激活窗口中，诊断记录可见按下、连续移动和松开。独立运行 [CUA-Bench Basic 1.0](https://github.com/trycua/cua/tree/6762bcf63b616c6de86ab7b2309686150913105b/libs/cua-bench/datasets/cua-bench-basic) 的 68 个变体，使用原题评分器和 deepseek-flash，单题最多六次决策。滑块通过 3/5，其中 1 题初值已正确。其余两题仍不达标。HTML 拖放为 0/5，可观察到拖动开始和结束但缺少提交。
- 本次同时扩展了模型操作集，结果只描述该环境下的行为。没有验证其他系统、官方 Linux 容器或完整客户端。

# UI 反馈（Fold S 实测 → Mac 端实现）

> 由 Fold S 端（DevEco Code）在真机验收后提出，按条目追加，最新在上。
> 每条包含：位置、现象、建议改法、验收口径。

## 2026-12-16 · 首页「今日行程 / 待办任务」条目缺 MacFloat 微交互

**分支**：`feat/phase4-files-manager-ui`（验收基线 `af786bb`）

**位置**：`apps/harmonyos7/entry/src/main/ets/pages/HomePage.ets`
- `taskRow()`（约 L252-291）：行容器 `Row`（`backgroundColor: gnx_nav_active_bg`、`borderRadius(10)`、`minHeight(46)`，已有 `.onHover` 写入 `hoverRowId` 用于展开右侧地图边条）
- 调用方：`scheduleCard()`（今日行程，`ForEach(todayProjects.slice(0, 4))`）与「待办任务」卡共用同一 `taskRow`

**现象**：这两张卡内的每条条目，鼠标悬停没有抬起与阴影、按下没有回落；其余 8 个页面（Files/Activity/Projects/Schedule/Calendar/Agent/Team + 顶栏）已用 `MacFloat` 覆盖，此处遗漏。

**不建议整卡加动效**：整卡（`GlassCard`）位移会带动卡内全部内容一起移动，并与卡内点击/滚动语义冲突；应下沉到「条目」粒度。

**建议改法**：只在 `taskRow` 最外层套一个 `MacFloat({ lift: -1, radius: 10 })`，不要给 `sideTag` / `mapEdgeBar` 单独加动效。

实施注意：
1. `MacFloat` 根 `Column` 无宽度，需内层 `.width('100%')` 撑满，否则悬停命中区塌陷。
2. 保留 `Row` 上原有 `.onHover`（`hoverRowId` 地图联动）与 `.onClick`：`MacFloat` 内部 `onHover`/`onTouch` 只改自身 `@State`，不拦截事件，可安全嵌套。
3. 行背景色保留在内层 `Row`，`MacFloat` 只负责 `translateY + shadow`；不要在其外层再写 `.animation` 或对背景色/透明度/缩放做插值（保持「零黑帧」约束）。
4. 检查 `GlassCard` 是否 `clip(true)` / overflow 隐藏：阴影 `radius 8 / offsetY 2` 不应被卡片裁切，必要时给列表 `Column` 增加 2–4vp 内边距。
5. 行间距 12vp 下，抬起 -1vp + 阴影 offsetY 2 视觉可接受，无需额外留白。

**验收口径（Fold S 复测）**：`uinput -M` 逐条悬停 → 布局树 y 位移 -2px（=-1vp，2x 密度）且相邻行不动；按下回基线；无黑闪/白闪；`hilog` 无 `JS_ERROR / TypeError / ReferenceError`。

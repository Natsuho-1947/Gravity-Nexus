# Design Guidelines
# 设计规范

## 1. Visual direction / 视觉方向

GNX should feel like a precise personal control workspace: restrained, technical, legible, and calm. Avoid generic neon cyberpunk styling and decorative complexity.  
GNX 应呈现为一个精密的个人控制工作空间：克制、技术感强、清晰易读且沉稳。避免泛滥的霓虹赛博朋克风格和无意义的装饰性复杂设计。

- Core palette: black, white, and neutral grays.  
  基础色彩：黑、白和中性灰。
- Accent: controlled orange for primary actions, active states, and important signals.  
  强调色：克制地使用橙色表现主要操作、激活状态和重要信号。
- Use color semantically; do not make every module colorful.  
  颜色应承担明确的语义，不要让每个模块都使用鲜艳色彩。
- Prefer clear hierarchy, strong alignment, compact information density, and generous spacing around important actions.  
  优先保证清晰的信息层级、严谨的对齐、紧凑的信息密度，以及重要操作周围充足的留白。
- Use subtle dividers, restrained corner markers, and precise iconography.  
  使用细腻的分隔线、克制的角标和精确的图标语言。
- Motion should communicate state, progress, or spatial relationships—not merely decorate.  
  动效应传达状态、进度或空间关系，而不只是装饰。

## 2. Information architecture / 信息架构

Initial bottom navigation:  
初步底部导航：

1. Home / 首页
2. Agent
3. Calendar / 日历
4. Files / 文件
5. Tasks / 任务

Validate labels, order, and navigation behavior through prototypes before treating them as immutable.  
在将导航名称、顺序和行为视为最终方案之前，先通过原型进行验证。

## 3. Key interaction patterns / 关键交互模式

### Agent

- Multiple sessions with clear provider identity.  
  支持多个会话，并清晰标识各自的 Provider。
- Streaming response and visible execution state.  
  支持流式响应，并展示明确的执行状态。
- Distinguish assistant text, tool activity, agent delegation, and approval requests.  
  清楚区分助手文本、工具活动、Agent 委派和审批请求。
- Render proposed calendar/file/task changes as structured review cards.  
  将日历、文件和任务变更提案呈现为结构化审核卡片。
- Show failures and retry state without hiding partial results.  
  展示失败和重试状态，不隐藏已经产生的部分结果。

### Calendar / 日历

- Month/week/day views.  
  支持月、周、日视图。
- Event details with location and travel context.  
  事件详情包含地点和出行上下文。
- Clearly distinguish proposed from confirmed events.  
  明确区分提议中的事件和已确认事件。
- Make user edits straightforward.  
  让用户能够方便地修改事件。
- Offer map-app handoff when supported.  
  在能力支持时提供跳转地图应用的入口。

### Files / 文件

- Show device/location, sync status, version, and conflict state.  
  展示设备/位置、同步状态、版本和冲突状态。
- Make offline and pending-transfer states explicit.  
  明确展示离线状态和待传输状态。
- Never imply a file is synchronized when it is only queued.  
  文件仅进入同步队列时，绝不能显示为已同步。

### Tasks / 任务

- Clear pending/running/completed/failed/cancelled states.  
  清晰展示待处理、运行中、已完成、失败和已取消状态。
- Show owner/agent, approvals, timestamps, and result artifacts.  
  展示任务所有者/Agent、审批信息、时间戳和结果产物。

### Home / 首页

- Today's overview, upcoming events, tasks needing attention, approvals, and agent shortcuts.  
  展示今日概览、即将到来的事件、需要关注的任务、待审批事项和 Agent 快捷入口。
- Prioritize actionable information over decorative dashboards.  
  优先展示可执行的信息，而不是装饰性的仪表盘。

## 4. Responsive behavior / 响应式行为

The Fold S must work in both tablet-like and expanded desktop-like window sizes. HarmonyOS tablets are also supported. Prefer adaptive navigation and resizable content regions; do not hard-code a single screen size. Verify fold posture, window resizing, keyboard, pointer, and touch behavior on real hardware.  
Fold S 必须同时适配类似平板的窗口尺寸和展开后的桌面式窗口尺寸，也需要支持 HarmonyOS 平板。优先采用自适应导航和可调整大小的内容区域，不要将界面硬编码为单一屏幕尺寸。必须在真实设备上验证折叠姿态、窗口缩放、键盘、指针和触控行为。

## 5. Accessibility and clarity / 无障碍与清晰度

- Maintain readable contrast and scalable text.  
  保持足够的文字对比度，并支持文字缩放。
- Do not encode state by color alone.  
  不要仅通过颜色表达状态。
- Provide clear focus, keyboard, and touch targets.  
  提供清晰的焦点状态，以及适合键盘和触控的操作目标。
- Use plain language for permissions and destructive actions.  
  权限说明和破坏性操作应使用直白易懂的语言。
- Distinguish local, remote, cached, and synchronized data.  
  明确区分本地、远程、缓存和已同步的数据。

## 6. Product language / 产品语言

Chinese is the primary user-facing language initially. Use concise, consistent terms for proposal, approval, synchronization, conflict, and agent execution. English technical names may remain in developer-facing diagnostics.  
初期以中文作为主要用户界面语言。提案、审批、同步、冲突和 Agent 执行等术语应简洁且保持一致。面向开发者的诊断信息可以保留英文技术名称。

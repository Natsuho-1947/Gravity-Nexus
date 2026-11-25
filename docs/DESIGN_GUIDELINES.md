# Design Guidelines

## 1. Visual direction

GNX should feel like a precise personal control workspace: restrained, technical, legible, and calm. Avoid generic neon cyberpunk styling and decorative complexity.

- Core palette: black, white, and neutral grays.
- Accent: controlled orange for primary actions, active states, and important signals.
- Use color semantically; do not make every module colorful.
- Prefer clear hierarchy, strong alignment, compact information density, and generous spacing around important actions.
- Use subtle dividers, restrained corner markers, and precise iconography.
- Motion should communicate state, progress, or spatial relationships—not merely decorate.

## 2. Information architecture

Initial bottom navigation:
1. Home
2. Agent
3. Calendar
4. Files
5. Tasks

Validate labels, order, and navigation behavior through prototypes before treating them as immutable.

## 3. Key interaction patterns

### Agent
- Multiple sessions with clear provider identity.
- Streaming response and visible execution state.
- Distinguish assistant text, tool activity, agent delegation, and approval requests.
- Render proposed calendar/file/task changes as structured review cards.
- Show failures and retry state without hiding partial results.

### Calendar
- Month/week/day views.
- Event details with location and travel context.
- Clearly distinguish proposed from confirmed events.
- Make user edits straightforward.
- Offer map-app handoff when supported.

### Files
- Show device/location, sync status, version, and conflict state.
- Make offline and pending-transfer states explicit.
- Never imply a file is synchronized when it is only queued.

### Tasks
- Clear pending/running/completed/failed/cancelled states.
- Show owner/agent, approvals, timestamps, and result artifacts.

### Home
- Today's overview, upcoming events, tasks needing attention, approvals, and agent shortcuts.
- Prioritize actionable information over decorative dashboards.

## 4. Responsive behavior

The Fold S must work in both tablet-like and expanded desktop-like window sizes. HarmonyOS tablets are also supported. Prefer adaptive navigation and resizable content regions; do not hard-code a single screen size. Verify fold posture, window resizing, keyboard, pointer, and touch behavior on real hardware.

## 5. Accessibility and clarity

- Maintain readable contrast and scalable text.
- Do not encode state by color alone.
- Provide clear focus, keyboard, and touch targets.
- Use plain language for permissions and destructive actions.
- Distinguish local, remote, cached, and synchronized data.

## 6. Product language

Chinese is the primary user-facing language initially. Use concise, consistent terms for proposal, approval, synchronization, conflict, and agent execution. English technical names may remain in developer-facing diagnostics.

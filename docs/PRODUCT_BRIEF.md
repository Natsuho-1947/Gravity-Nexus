# Product Brief — Gravity Nexus (GNX) / 引枢

## 1. Product definition

Gravity Nexus is a personal AI workspace that connects the user's agents, conversations, tasks, calendar, files, and devices in one user-controlled environment.

It is not merely a chatbot interface or an agent launcher. It is the coordination layer where personal context and work artifacts are organized, inspected, edited, synchronized, and safely acted upon.

**Positioning:** Personal AI Workspace  
**Brand:** Gravity Nexus  
**Short name:** GNX  
**Chinese name:** 引枢  
**Tagline:** Connect. Coordinate. Control. / 连接一切，协调万物。

## 2. Product promise

- Talk to the user's chosen AI agents through a consistent workspace.
- Turn natural-language intent into structured tasks, events, and file operations.
- Coordinate specialist agents while keeping the user in the approval loop.
- Keep workspace data available across HarmonyOS, macOS, and Windows devices.
- Let the user inspect and manually change every important record.

## 3. Primary experience

A user discusses a restaurant with an agent and says: "Arrange this for tomorrow after work."

The system should:
1. Resolve the reference using the conversation context.
2. Check the user's calendar for conflicts.
3. Estimate travel time and identify a suitable departure time, using available authorized services.
4. Prepare a structured event proposal with venue, time, route details, and source context.
5. Show the proposal for user review and editing.
6. Only after confirmation, create the event in GNX Calendar.
7. Synchronize it to the HarmonyOS system calendar when configured.
8. Show the location and allow the user to open navigation in a supported map app.
9. Accept later changes such as changing the time, moving the venue, or leaving earlier.

This is a target workflow, not a claim that these integrations are already implemented.

## 4. Product areas

- **Home:** today's overview, upcoming events, pending approvals, active tasks, and shortcuts.
- **Agent:** multi-session conversations, streaming responses, tool activity, task progress, attachments, and approval cards.
- **Calendar:** month/week/day views, event details, locations, travel context, and system-calendar synchronization.
- **Files:** synchronized folders, device locations, transfers, versions, and conflict resolution.
- **Tasks:** pending, running, completed, failed, and approval-required work.

Initial bottom navigation proposal: Home, Agent, Calendar, Files, Tasks. Validate through prototyping.

## 5. Users and devices

The initial product is for one primary user and their trusted devices. The first client target is MateBook Fold S running HarmonyOS. HarmonyOS tablets are also required. macOS and Windows participate in file synchronization and workspace workflows.

A shared ArkTS/ArkUI business layer is preferred where supported, with responsive layouts and device-capability adapters. Same OS branding/version does not guarantee identical APIs, permissions, window behavior, or background execution; verify on actual devices.

## 6. Non-goals for the first milestone

- A public multi-tenant SaaS product.
- Autonomous agents with unrestricted access.
- A complex microservice fleet.
- A custom map/navigation engine.
- Replacing each provider's native conversation history.
- A polished dashboard before the core end-to-end workflow works.

## 7. Success criteria

The first meaningful success is a complete, inspectable workflow: HarmonyOS client connects to GNX services and an OpenClaw agent; the agent proposes a calendar event; the user edits and approves it; GNX stores it; and configured system-calendar synchronization is verified. The next proof is a file uploaded from HarmonyOS and accessed from Mac and Windows through the same storage system.

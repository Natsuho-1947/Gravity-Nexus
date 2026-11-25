# Design Notes

## Product character

**Confirmed direction:** GNX should feel like a precise, restrained personal command workspace rather than a generic chatbot wrapper.

- Visual language: industrial, technical, precise, calm.
- Palette: black, white, and gray as the foundation, with orange as a controlled accent.
- Prefer clear hierarchy, legible status, meaningful density, and purposeful motion.
- Avoid decorative sci-fi noise, gratuitous gradients, and interfaces that look AI-generated.
- Chinese should be the primary user-facing language.

## Interaction principles

- The workspace should expose real objects—events, tasks, files, agents, approvals—not hide everything inside chat.
- Chat is an interaction surface and command interface, not the sole source of truth.
- Important agent actions should be previewed as structured proposals with clear impact and approval controls.
- Show provenance and state: who or what created/modified an item, when it changed, and whether it is pending approval or synchronized.
- Make manual editing first-class. Agent-generated data must not become difficult to inspect or correct.

## Calendar experience

The intended flow is conversational but structured: discuss a destination, ask to arrange a visit, review schedule and travel context, inspect a proposed event, approve it, then synchronize it to supported calendars and offer map handoff.

## Cross-device experience

The HarmonyOS client is the first target. Mac and Windows clients/sync services are part of the broader workspace vision. Do not assume identical background execution or filesystem behavior across platforms.

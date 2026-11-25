# Curated Chat History

This file is a compact index of important project discussions, not a verbatim export of ChatGPT conversations.

## How to use this file

- Treat the structured documents in `docs/` as the current specification.
- Use [Discussion Index](DISCUSSIONS.md), [Design Notes](DESIGN_NOTES.md), [Technical Research](TECHNICAL_RESEARCH.md), and [Open Questions](OPEN_QUESTIONS.md) to recover rationale and unresolved topics.
- When continuing in a new ChatGPT conversation, provide the repository URL and ask the assistant to inspect these files before proposing changes.
- When continuing in DevEco Code, open the repository root and ask it to read `AGENTS.md`, the relevant `docs/` files, and the GNX context skill.

## Initial project context captured

1. **Product definition:** GNX / 引枢 is a user-owned personal AI Workspace connecting agents, chat, calendar, tasks, files, and devices.
2. **Authority model:** the user owns the workspace; agents collaborate through scoped capabilities; consequential actions require approval.
3. **Calendar scenario:** natural-language planning should become a structured event proposal, reviewed by the user before writing and synchronizing.
4. **File workspace:** selected files/folders should synchronize across HarmonyOS, Mac, and Windows, with conflict and version handling.
5. **Agent ecosystem:** OpenClaw is the first candidate; DeepSeek Harness, Codex, and Xiaoyi Work are candidates subject to capability verification.
6. **Development workflow:** ChatGPT is the product/engineering discussion workspace; GitHub stores curated durable context; DevEco Code works against a local clone.

## Archiving policy

No complete conversation transcript has been imported. Add only relevant, reviewed excerpts or summaries when the user asks for transcript-level preservation. Remove unrelated personal details and all secrets before committing.

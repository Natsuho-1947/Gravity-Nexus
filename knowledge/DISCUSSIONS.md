# Discussion Index

This file indexes durable themes from project-planning conversations. It is a curated summary, not a verbatim transcript.

## Product vision and ownership

**Status: Confirmed direction**

GNX is a personal AI Workspace that connects agents, conversations, tasks, calendar events, files, and devices. The user remains the workspace owner; agents are collaborators. See [Product Brief](../docs/PRODUCT_BRIEF.md) and [Security and Permissions](../docs/SECURITY_AND_PERMISSIONS.md).

## Calendar and location-aware planning

**Status: Confirmed product goal; implementation details open**

A user may discuss a place or restaurant with an agent and then ask it to arrange a future visit. The agent should be able to inspect relevant schedule context, estimate journey needs using supported services, and prepare a structured event proposal. The user reviews and approves it before GNX writes the event. GNX should then synchronize the approved event with the HarmonyOS system calendar where supported. Map handoff/navigation is part of the intended experience.

## Cross-device file workspace

**Status: Confirmed product goal; sync strategy open**

The user wants selected folders/files to stay synchronized across the HarmonyOS device, Mac, and Windows. The storage node is intended to hold canonical file content, while clients synchronize through controlled services. Full, selective, or hybrid synchronization behavior still needs design and testing.

## Agent collaboration

**Status: Confirmed direction; provider capabilities to verify**

A primary agent coordinates work. Specialist agents may include OpenClaw, DeepSeek Harness, Codex, and potentially Huawei Xiaoyi Work. The primary agent must request user approval before invoking another agent. Provider-specific capabilities must be verified rather than assumed.

## Development workflow and repository context

**Status: Confirmed workflow preference**

The user intends to discuss GNX development in ChatGPT and use the GitHub repository as durable project context for coding tools such as DevEco Code. The preferred workflow is to clone the repository locally, let the coding tool read project instructions and docs, then pull/push changes through Git.

A new ChatGPT conversation can use the repository as a recovery point, but it should explicitly inspect the relevant files; GitHub is not an automatic mirror of every chat turn.

## Open implementation topics

See [Open Questions](OPEN_QUESTIONS.md) for device SDK, DevEco Code, synchronization, calendar integration, network access, and deployment validation.

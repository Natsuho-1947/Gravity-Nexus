# Technical Research and Verification

This file separates architectural direction from facts that still require official documentation or device testing.

## Current architecture direction

**Working direction**
- HarmonyOS client: ArkTS + ArkUI.
- Backend: Node.js modular monolith, REST API, optional WebSocket/event delivery.
- Shared data store: PostgreSQL as intended source of truth.
- Local prototyping/cache: SQLite where useful.
- Agent integration: provider adapters; OpenClaw is the first candidate.
- File storage: separate storage node accessed through controlled APIs.
- Mac mini is intended to host agent services; storage should be a separately managed responsibility.
- Avoid exposing the database or raw storage service directly to the public internet.

## Device and development environment

**To verify**
- Exact MateBook Fold S operating-system/build details and supported HarmonyOS SDK/API level.
- Exact DevEco Studio and DevEco Code versions available on the device.
- Whether DevEco Code reads repository-root `AGENTS.md` and the project's `.deveco/skills/` structure as expected in the installed version.
- Whether the local device can clone, build, debug, and deploy the intended HarmonyOS project.
- Actual free disk space and whether SDKs, build caches, and project dependencies fit comfortably.

Do not infer support from product naming alone. Validate against current official Huawei documentation and the actual device.

## Calendar integration

**To verify**
- HarmonyOS Calendar Kit availability and permissions for the target API level.
- Read/write event capabilities, recurrence, reminders, location fields, and synchronization behavior.
- Whether background sync can be reliable under HarmonyOS lifecycle and power restrictions.
- Conflict behavior when users edit events in GNX and the system calendar independently.

## Networking and synchronization

**To verify**
- LAN-first connectivity and remote access design (for example, whether a private overlay network is needed).
- Secure device enrollment, authentication, revocation, and per-device permissions.
- Background transfer limits on HarmonyOS and practical resumable-sync behavior.
- File versioning, conflict handling, offline edits, and selective-sync semantics.

## Agent providers

**To verify**
- OpenClaw and DeepSeek Harness interfaces, authentication, session/history access, task execution, and timeout behavior.
- Codex integration options and permission boundaries.
- Whether Xiaoyi Work exposes supported APIs or agent-to-agent interfaces suitable for GNX.
- Provider-specific capabilities must be represented explicitly; do not assume all agents can access the same tools or data.

## Reliability requirements

The architecture should account for idempotent operations, retry safety, event versioning, audit trails, and stale-state detection. A timeout must not cause duplicate calendar events, file operations, or agent launches.

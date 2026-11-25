# Open Questions

These items remain unresolved. Do not treat them as settled design decisions.

## Development environment

- [ ] Confirm the exact Fold S model, OS build, DevEco Studio version, DevEco Code version, and SDK/API level.
- [ ] Verify the local Git workflow and whether DevEco Code reads `AGENTS.md` and `.deveco/skills/gnx-context/SKILL.md`.
- [ ] Measure actual free storage and determine a practical SDK/build-cache budget.
- [ ] Establish the first minimal ArkUI project and prove build/deploy/debug on the target device.

## Calendar

- [ ] Verify HarmonyOS Calendar Kit capabilities and permission model for the target API level.
- [ ] Decide which event fields GNX owns and how two-way synchronization maps fields.
- [ ] Define duplicate detection, conflict resolution, recurring-event handling, and deletion semantics.
- [ ] Decide whether calendar sync is foreground-only initially or requires a background strategy.

## File synchronization

- [ ] Choose full, selective, or hybrid sync as the default.
- [ ] Define storage-node hardware, filesystem, backup, and recovery strategy.
- [ ] Define file versioning, conflict copies, resumable transfer, and deletion/tombstone behavior.
- [ ] Determine the first supported folder-selection and permission model on each platform.

## Agent orchestration

- [ ] Define the primary-agent interface and provider adapter contract.
- [ ] Verify OpenClaw and DeepSeek Harness capabilities against current official interfaces.
- [ ] Verify Codex and Xiaoyi Work integration possibilities before committing to them.
- [ ] Define agent invocation approval UX, cancellation, timeout, retry, and duplicate-prevention behavior.
- [ ] Decide what conversation context may be imported into GNX and what remains provider-owned.

## Backend and networking

- [ ] Confirm deployment topology for Mac mini, storage node, and clients.
- [ ] Decide LAN-only versus secure remote access for the first release.
- [ ] Define authentication, device enrollment, revocation, and secret storage.
- [ ] Confirm whether PostgreSQL is appropriate for the first implementation or whether a smaller prototype should begin with SQLite.

## Product scope

- [ ] Define the smallest end-to-end prototype that proves chat → proposal → user approval → GNX calendar record.
- [ ] Decide whether map routing is part of the first milestone or a later integration.
- [ ] Define the initial file-sync milestone separately from calendar/agent orchestration.

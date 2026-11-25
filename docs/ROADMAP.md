# Roadmap

This roadmap is staged by risk reduction. Dates are intentionally omitted until the development environment and hardware are verified.

## Phase 0 — Repository and environment
- [x] Create private GitHub repository.
- [x] Establish initial product and architecture documentation.
- [ ] Verify Fold S model, HarmonyOS version, DevEco Studio version, SDK, storage headroom, and build capability.
- [ ] Verify DevEco Code availability and project-skill discovery behavior.
- [ ] Create a minimal HarmonyOS app and run it on target hardware.

**Exit condition:** reproducible local build and launch on Fold S, with tablet layout strategy understood.

## Phase 1 — Workspace foundation
- [ ] Define API contracts and authentication/device pairing.
- [ ] Establish backend project structure and local development environment.
- [ ] Define initial database migrations and audit/provenance conventions.
- [ ] Implement health/status endpoint and client connection.
- [ ] Add basic Home and navigation shell.

**Exit condition:** authenticated HarmonyOS client reads workspace status from the backend.

## Phase 2 — First agent workflow
- [ ] Implement Agent Hub provider interface.
- [ ] Connect OpenClaw through a server-side adapter.
- [ ] Support sessions, messages, streaming updates, and provider errors.
- [ ] Add approval records and delegation confirmation.
- [ ] Prevent duplicate side effects after provider timeouts.

**Exit condition:** user can chat with OpenClaw through GNX and inspect task/execution state.

## Phase 3 — Calendar end-to-end
- [ ] Implement GNX Calendar as canonical data.
- [ ] Agent can propose a structured event, not directly commit it.
- [ ] User can inspect and edit the proposal.
- [ ] User approval commits the event to GNX.
- [ ] Verify HarmonyOS Calendar Kit permissions and synchronization behavior.
- [ ] Implement event mapping and conflict handling.
- [ ] Add location details and map-app handoff.

**Exit condition:** the primary restaurant-to-calendar workflow works with clear approval and no duplicate events.

## Phase 4 — File storage and synchronization
- [ ] Define Storage Node API and object/version layout.
- [ ] Implement upload/download, chunking, resume, and hash verification.
- [ ] Implement sync-folder configuration and offline queue.
- [ ] Implement conflict handling and version history.
- [ ] Prototype HarmonyOS client integration.
- [ ] Implement or select macOS and Windows sync clients.

**Exit condition:** one designated folder synchronizes reliably across HarmonyOS, Mac, and Windows.

## Phase 5 — Multi-agent and advanced workflows
- [ ] Add DSH adapter after protocol verification.
- [ ] Add Codex adapter with repository-scoped permissions.
- [ ] Investigate Xiaoyi Work / Huawei Agent / A2A official integration options.
- [ ] Add coordinator planning, approval, monitoring, and result validation.
- [ ] Add notifications and robust retry/reconciliation.

## Phase 6 — Hardening
- [ ] Threat model and permission review.
- [ ] Backup/restore drills.
- [ ] Offline and network-failure testing.
- [ ] Device-loss and credential-revocation testing.
- [ ] Performance and memory profiling on Fold S and tablets.
- [ ] Accessibility, localization, and responsive-layout review.

## Guiding rule

Do not build a large dashboard before proving a complete workflow. Prioritize the smallest vertical slice that validates the product's core promise.

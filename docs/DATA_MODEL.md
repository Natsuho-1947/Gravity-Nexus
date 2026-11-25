# Data Model — Conceptual Baseline

This document describes domain concepts, not finalized SQL schemas. IDs should be stable UUIDs unless a verified platform constraint requires otherwise.

## 1. Core entities

### User and Device
- User: workspace owner and policy authority.
- Device: paired client identity, platform, capabilities, last-seen state, credential reference, and revocation status.

### CalendarEvent
- id, title, description
- start_at, end_at, timezone
- location name, address, latitude/longitude when available
- status (proposed, confirmed, cancelled)
- source proposal/session/task references
- version, created_at, updated_at
- modified_by (user or agent/provider identity)

### Task
- id, title, description, status
- priority, due_at, parent_task_id
- assigned_agent/provider (optional)
- approval state, result references
- version and provenance fields

### File and Folder
- id, parent_id, name, MIME type, size
- storage object key, content hash
- current version, owner, access policy
- sync-folder membership and device availability
- timestamps and provenance

### FileVersion
- id, file_id, version number
- object key, content hash, size
- created_by, created_at
- optional change summary

### AgentProvider / AgentSession
- provider ID, adapter type, capabilities, connection status
- session ID, provider session reference, title
- optional workspace context references
- provider history remains external unless imported

### AgentTask
- id, provider ID, provider task reference
- requesting session, task description
- status, idempotency key, timestamps
- requested permissions, approval reference
- output artifact references and error details

### Approval
- id, requester, action type, human-readable summary
- affected record/resource references
- requested scopes, risk level, expiry
- decision (pending, approved, rejected, expired)
- decided_by, decided_at

### SyncJob
- id, file/folder, source and destination device
- direction, status, bytes transferred
- retry count, checkpoint, error
- expected and observed content hashes

### AuditEntry
- actor, action, target, timestamp
- request/operation ID, result
- before/after version references
- avoid storing secrets or unnecessary personal content

## 2. Provenance and concurrency

Every important mutation should record:
- `modified_by`: user, system, or provider/agent identity
- `version`: monotonically increasing record version
- `updated_at`
- `operation_id`: stable idempotency/correlation ID

Use optimistic concurrency (for example, If-Match/version preconditions). If a user's manual edit races with an agent proposal, reject or surface the conflict; do not silently overwrite the user's change.

## 3. Calendar synchronization mapping

GNX Calendar is the canonical source. A separate mapping record should associate:
- GNX event ID
- external system event ID
- external calendar/account identifier
- last synchronized version/time
- sync direction/status and last error

Handle duplicate creation, deletion semantics, permission loss, and two-sided edits explicitly. System calendar is a synchronized projection, not the authority.

## 4. File synchronization

File content is stored on the Storage Node; the database tracks metadata and versions. Synchronization must support incremental changes, resumable transfers, integrity checks, offline queues, and conflict copies or user-mediated resolution.

## 5. Conversation linkage

A calendar event or task may link to an AgentSession, AgentTask, or source message reference. Do not copy full provider conversation histories into GNX by default.

## 6. Schema evolution

Use explicit schema migrations and versioned API/event contracts. Back up before migrations involving real user data. Never run destructive migrations automatically against production data.

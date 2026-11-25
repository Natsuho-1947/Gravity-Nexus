# Agent Ecosystem and Approval Model

## 1. Orchestration model

The user selects one primary Agent as the coordinator. The coordinator interprets requests, creates plans, proposes specialist delegation, tracks progress, checks outputs, handles failures, and reports a consolidated result.

**Approval mode is mandatory:** before the coordinator invokes another agent to perform a task, it must ask the user and receive explicit permission. The coordinator cannot treat silence, prior unrelated approval, or an agent's own recommendation as consent.

## 2. Candidate agents

| Agent | Intended role | Status |
|---|---|---|
| OpenClaw | Personal assistant, memory, scheduling, automation | First integration candidate |
| DeepSeek Harness (DSH) | Alternative agent/runtime integration | Planned adapter |
| Codex | Software engineering, repository changes, tests | Planned adapter |
| Xiaoyi Work | HarmonyOS-side office/document/work assistance | Capability/API verification required |

No provider should be assumed to support every capability. Each adapter must publish a capability manifest and report unsupported operations honestly.

## 3. Coordinator responsibilities

- Understand user intent and preserve relevant conversation context.
- Convert requests into structured plans and task proposals.
- Explain which agent is proposed, why, and what data it will receive.
- Request approval before delegation.
- Pass only the minimum context and permissions needed.
- Track queued/running/succeeded/failed/cancelled states.
- Handle timeouts and retries without duplicate side effects.
- Validate returned artifacts and reconcile them with GNX state.
- Present results, uncertainties, and required user decisions.

## 4. Adapter contract (conceptual)

A provider adapter should normalize:
- Provider identity and capabilities
- Session creation and lookup
- Message submission
- Streaming message/event updates
- Attachment references
- Task status and result artifacts
- Cancellation and timeout behavior
- Error classification and retry hints

The adapter must preserve provider-specific IDs and metadata without leaking provider internals into core domain models.

## 5. Approval lifecycle

```text
User request
   ↓
Coordinator plan
   ↓
Delegation proposal (agent, purpose, context, requested permissions)
   ↓
User approval ── no → cancelled / revise proposal
   │ yes
   ▼
Execute through adapter
   ↓
Validate result
   ↓
Present result and proposed workspace mutations
   ↓
User approval for consequential mutations
   ↓
Commit to canonical GNX data
```

Approval to delegate is not automatically approval to modify calendar records, overwrite files, send messages, or publish content. Those actions may require separate approval depending on their impact and the user's configured policy.

## 6. Idempotency and duplicate prevention

Every delegated task and side-effecting operation should have a stable operation ID/idempotency key. Retries must query or resume the existing operation where possible rather than create duplicates. Provider timeouts must be treated as an unknown outcome until reconciled.

## 7. Xiaoyi Work integration caution

A user-visible ability to hand work between Huawei devices does not prove that third-party applications can remotely create arbitrary Xiaoyi Work tasks or invoke its execution engine. Verify official APIs, permissions, A2A/Agent capabilities, and supported deployment paths before implementation. Until then, treat file/task handoff as an exploratory integration, not a guaranteed remote-control feature.

## 8. Data ownership

GNX owns calendar events, tasks, file metadata, approvals, and audit records. Provider-owned chat histories remain with their providers unless the user explicitly imports them. Agent switching must not orphan GNX workspace records.

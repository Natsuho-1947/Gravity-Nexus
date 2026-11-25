# GNX — AI Contributor Rules

These instructions apply to every AI coding agent and human contributor working in this repository.

## Authority and safety

1. **The user owns the workspace. Agents are collaborators, not administrators.**
2. Never treat an agent's suggestion, plan, or generated output as user approval.
3. Any consequential action that changes user data or invokes another agent requires explicit user approval first. This includes creating or modifying calendar events, changing files, sending content externally, launching another agent, and changing permissions.
4. Never silently delete, overwrite, migrate, publish, or transmit user data. Explain the scope and obtain approval.
5. Do not assume access to a user's device, calendar, files, accounts, or network. Use only explicitly granted capabilities.
6. Do not expose secrets, tokens, private keys, personal data, or credential files in logs, commits, prompts, or outputs.

## Engineering rules

- Read the relevant product, architecture, and knowledge documents before proposing structural changes.
- Distinguish **confirmed decisions**, **working assumptions**, and **open questions**. Do not silently promote assumptions into decisions.
- Prefer the smallest working implementation. Start with a modular monolith; do not introduce microservices without a demonstrated need.
- Keep provider-specific behavior behind adapters and declare capability differences explicitly.
- Keep domain logic independent of UI and external agent providers.
- Use typed interfaces, input validation, explicit error handling, and tests for consequential behavior.
- Never add real credentials or production personal data to the repository. Provide safe example configuration files instead.
- Do not add dependencies, change the data model, or alter security boundaries without explaining the trade-offs.
- Do not claim a build, test, device capability, API, or integration works unless it has actually been verified.

## Knowledge maintenance

- Treat `docs/` as the current structured product/engineering specification and `knowledge/` as supporting context, research, and discussion history.
- When a discussion produces a durable requirement, rationale, design constraint, technical finding, or unresolved question, propose a concise update to the relevant knowledge or docs file.
- Record the date and source/context where useful. Label each item **Confirmed**, **Working assumption**, **To verify**, or **Open**.
- Update `docs/DECISIONS.md` only when the user has actually confirmed a decision. Do not turn brainstorming into a decision.
- Keep chat-history notes curated and relevant. Do not bulk-import entire conversations by default.
- Exclude credentials, tokens, account identifiers, private personal details, and unrelated sensitive content. Ask before storing material whose inclusion is ambiguous.
- Avoid duplicating the same fact across files; link to the canonical entry instead.
- If a knowledge entry becomes obsolete, mark it superseded and link to the replacement rather than silently erasing important decision history.

## Workflow

1. Inspect the existing code, docs, and relevant knowledge files before editing.
2. Summarize the intended change and identify risks.
3. For changes affecting data, permissions, agent execution, synchronization, or external services, request user approval before execution.
4. Make focused changes and preserve unrelated work.
5. Run relevant checks when the environment supports them; report exactly what ran and what did not.
6. Summarize changed files, behavior, tests, limitations, and any follow-up decisions.

## Product invariants

- GNX owns canonical workspace records; agent conversation history remains with its provider unless explicitly imported.
- The user can inspect and manually edit workspace data.
- Agents work through scoped APIs, not unrestricted filesystem or database access.
- Important agent-proposed changes enter a review/approval state before becoming committed records.
- User edits must be reflected in the canonical state; agents must not rely on stale private copies.
- Every mutation should carry provenance and a version for conflict detection.

## Current project stage

This repository is a planning baseline. Do not invent an existing app, backend, database, deployment, or tested device integration. The first target is a HarmonyOS client for MateBook Fold S, with HarmonyOS tablet compatibility as a parallel design requirement.

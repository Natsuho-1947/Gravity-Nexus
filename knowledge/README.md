# GNX Knowledge Base

This directory preserves durable project context that is useful across conversations and coding sessions.

## How the repository is divided

- `docs/`: current structured product and engineering specification.
- `docs/DECISIONS.md`: user-confirmed decisions and their rationale.
- `knowledge/DISCUSSIONS.md`: topic index and concise summaries of important discussions.
- `knowledge/DESIGN_NOTES.md`: interaction, industrial-design, and visual-language notes.
- `knowledge/TECHNICAL_RESEARCH.md`: technical findings, constraints, and verification status.
- `knowledge/OPEN_QUESTIONS.md`: unresolved choices and items requiring tests or research.
- `knowledge/CHAT_HISTORY.md`: curated pointers and summaries, not a full raw transcript archive.

## Status labels

- **Confirmed** — explicitly agreed by the user or verified in the project.
- **Working assumption** — a useful provisional direction that may change.
- **To verify** — depends on documentation, device testing, or implementation evidence.
- **Open** — no decision has been made.

## Update policy

1. Capture durable outcomes, not every conversational turn.
2. Keep original chat transcripts outside the repository unless the user explicitly asks to archive them.
3. Do not automatically import every ChatGPT conversation. A new conversation should only add relevant project context after review.
4. Never store passwords, API keys, tokens, private account identifiers, or unrelated personal information.
5. Include dates when they help establish freshness; use the actual discussion date when known and do not invent one.
6. When a confirmed requirement changes, update the canonical document and add a decision-log entry where appropriate.
7. Prefer concise summaries with links to canonical docs over duplicated copies.

The repository is the durable project reference, but it is not a live mirror of ChatGPT. Updates must be deliberately prepared and committed.

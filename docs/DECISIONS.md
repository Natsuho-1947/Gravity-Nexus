# Decision Log

This log separates confirmed user decisions from working directions and unresolved questions. Update it when the user explicitly decides or changes a direction.

## Confirmed

| ID | Decision | Notes |
|---|---|---|
| D-001 | Product name is Gravity Nexus | Short name GNX; Chinese name 引枢 |
| D-002 | Product category is Personal AI Workspace | Connect agents, calendar, files, tasks, and devices |
| D-003 | User remains the authority | Agents are collaborators, not administrators |
| D-004 | Agent orchestration uses approval mode | Ask the user before invoking another agent |
| D-005 | GNX owns canonical calendar data | Support two-way synchronization with HarmonyOS system calendar |
| D-006 | File center is a multi-device synchronization space | Designated folders should sync across tablet, Mac, and Windows |
| D-007 | Separate Storage Node | Actual file data is stored on a separate server from the Mac mini agent host |
| D-008 | Fold S is the first development/runtime target | HarmonyOS tablets must also be supported |
| D-009 | User wants memory-conscious implementation | Fold S has 16 GB RAM; actual free storage is not yet verified |

## Working technical direction (not final deployment commitments)

| ID | Direction | Revisit when |
|---|---|---|
| W-001 | HarmonyOS client with ArkTS + ArkUI | After SDK and device verification |
| W-002 | Node.js Workspace API, REST + optional WebSocket | During API prototype |
| W-003 | PostgreSQL as intended shared canonical DB | Before backend implementation |
| W-004 | Modular monolith initially | Reassess with measured scale/operational needs |
| W-005 | OpenClaw as first agent adapter | During first integration |
| W-006 | Tailscale is a candidate for private remote access | When remote-access requirements are decided |

## Open questions

- O-001: What exact DevEco Studio / DevEco Code versions are available on Fold S?
- O-002: How much free disk space remains, and what are the actual SDK/toolchain requirements?
- O-003: Which HarmonyOS Calendar Kit APIs and permissions are available on the target SDK/device?
- O-004: What background execution and transfer behavior can the HarmonyOS app reliably use?
- O-005: Is remote access LAN-only, LAN + Tailscale, or another design?
- O-006: Is file sync selective, full, or hybrid beyond the confirmed designated-folder requirement?
- O-007: What official Xiaoyi Work / Huawei Agent / A2A APIs are available to third-party apps?
- O-008: Where should the initial Workspace API and database run?
- O-009: Which storage protocol and desktop sync clients best fit the separate Storage Node?

## Change policy

Do not rewrite confirmed decisions based on an AI's inference. When a decision changes, preserve the previous entry as superseded and add the new decision with date/context.

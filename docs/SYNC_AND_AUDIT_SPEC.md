# Sync Conflict Resolution & Activity Audit
# 同步冲突解决与操作审计规范

**Status: Accepted product direction / 状态：已确认的产品方向**  
**Related decisions: D-019, D-020, D-021 / 关联决策：D-019、D-020、D-021**

## 1. Purpose / 目标

GNX must remain usable when the network, Hub, Agent Runtime, or Storage Node is unavailable. Local workspace data remains available for reading and editing, and changes are queued for later synchronization.  
无论网络、Hub、Agent Runtime 或 Storage Node 是否可用，GNX 都必须保持可用。用户可以继续读取和编辑本地工作空间数据，变更进入待同步队列，待条件恢复后再同步。

The client is the canonical owner of workspace data. Remote copies and Agent outputs are collaborators' inputs, not permission to overwrite local data silently.  
客户端是工作空间数据的权威所有者。远端副本和 Agent 输出属于协作者输入，不构成静默覆盖本地数据的授权。

## 2. Synchronization model / 同步模型

- Every local mutation is committed to local persistent storage first; network synchronization must never block or roll back a successful local save.  
  每次本地变更必须先写入本地持久化存储；网络同步不得阻塞或回滚已成功的本地保存。
- Record each mutation in a durable Outbox with a unique operation ID, entity ID, base revision, resulting revision, actor, timestamp, and payload or patch.  
  每次变更写入持久化 Outbox，包含唯一操作 ID、实体 ID、基础版本、结果版本、操作者、时间戳及数据载荷或补丁。
- Delivery is retryable and idempotent. Replaying the same operation ID must not create duplicate side effects.  
  同步投递必须支持重试和幂等；重复提交同一操作 ID 不得产生重复副作用。
- On reconnect, exchange revision/change metadata before applying remote changes. Never treat "latest timestamp wins" as a universal conflict policy.  
  重新联网时，先交换版本与变更元数据，再应用远端变更。不得把“时间戳较新者胜出”作为通用冲突策略。
- Keep explicit sync states such as Local only, Pending, Syncing, Synced, Conflict, and Failed; expose actionable failure details to the user.  
  明确维护“仅本地、待同步、同步中、已同步、冲突、失败”等状态，并向用户展示可操作的失败原因。

## 3. Conflict detection and user choices / 冲突检测与用户选择

A conflict exists when two or more branches changed the same entity from a shared base revision before those changes were reconciled. Detect conflicts using entity revisions and field-level change metadata, not timestamps alone.  
当两个或多个分支基于同一基础版本分别修改同一实体，且尚未完成协调时，即构成冲突。冲突检测应使用实体版本和字段级变更元数据，而不只是时间戳。

The conflict view must show the local version, incoming version, changed fields, actor/source, and the common base where available.  
冲突界面必须展示本地版本、传入版本、发生变化的字段、操作者/来源，以及可获得时的共同基础版本。

For each conflict, offer these choices where applicable:  
对于每个冲突，在适用时提供以下选择：

1. **Keep local** — retain the current client value and publish it as the next reconciled revision.  
   **保留本地**——保留客户端当前值，并将其作为协调后的新版本发布。
2. **Use incoming** — accept the remote/Agent value after showing the exact changes; this is an explicit user decision, not an automatic overwrite.  
   **采用远端**——展示具体差异后接受远端/Agent 值；这是用户的明确决定，不是自动覆盖。
3. **Merge manually** — resolve field by field, allowing the user to combine compatible changes.  
   **手动合并**——按字段逐项处理，允许用户组合彼此兼容的变更。
4. **Decide later** — keep both versions or a recoverable conflict snapshot and leave the entity marked Conflict.  
   **稍后处理**——保留双方版本或可恢复的冲突快照，并将实体标记为“冲突”。

When different fields changed independently, GNX may propose an automatic field-level merge if the merge is deterministic and lossless. The user must be able to inspect the proposed result. Same-field edits, delete-vs-edit, schema mismatch, and uncertain merges require explicit resolution; never silently discard either side.  
当不同字段被独立修改时，如果合并过程确定且无损，GNX 可以提出字段级自动合并建议，但用户必须能够检查合并结果。同一字段冲突、删除与编辑冲突、结构版本不兼容及无法确定的合并必须显式处理；不得静默丢弃任何一方。

A user's direct edit must take precedence over an unapproved Agent proposal. Agent changes that are permitted to commit under the approval policy must still pass through the same revision and audit pipeline.  
用户直接编辑优先于尚未批准的 Agent 提案。即使 Agent 变更符合审批策略并获准提交，也必须经过相同的版本控制与审计流程。

Every resolution creates a new revision and an audit event recording the selected strategy, the alternatives, and the resulting values.  
每次冲突解决都必须生成新版本，并记录所选策略、可选方案及最终结果的审计事件。

## 4. Workspace Activity History / 工作平台操作历史

Provide a dedicated **Activity History / 操作历史** area in the GNX workspace platform. It is a chronological, searchable, filterable audit timeline, not merely a debug console.  
在 GNX 工作平台中提供独立的**操作历史**区域。它是按时间排列、可搜索和筛选的审计时间线，而不只是调试控制台。

Each event should include, when applicable:  
每条事件应在适用时包含：

- Event ID and correlation/transaction ID. / 事件 ID 与关联/事务 ID。
- Timestamp with timezone and monotonic ordering metadata where needed. / 带时区的时间戳，以及必要时用于排序的单调序号。
- Actor type and identity: User, Master Agent, Worker Agent, Sync Engine, device, or system. / 操作者类型与身份：用户、主控 Agent、工作 Agent、同步引擎、设备或系统。
- Action and target: created, edited, deleted, imported, approved, rejected, synced, conflicted, resolved, failed. / 操作与目标：创建、编辑、删除、导入、批准、拒绝、同步、冲突、解决、失败等。
- Entity type and stable entity ID; changed field names and a readable before/after diff when safe. / 实体类型与稳定实体 ID；发生变化的字段名，以及在安全允许时可读的变更前后差异。
- Origin/creator separately from last modifier; Agent/provider identity where applicable. / 将来源/创建者与最后修改者分开记录；适用时记录 Agent/Provider 身份。
- Device, sync direction, base/result revisions, operation ID, outcome, and error classification. / 设备、同步方向、基础/结果版本、操作 ID、结果及错误分类。
- Conflict resolution choice and reference to the preserved competing versions. / 冲突解决方式，以及保留的竞争版本引用。

The UI should support filters for time range, actor, entity type, action, device, and sync status; selecting an event opens its detail and related events.  
界面应支持按时间范围、操作者、实体类型、操作类型、设备和同步状态筛选；选择事件后可查看详情及关联事件。

Keep **origin/creator** distinct from **last_modified_by**. For example, an event created by the user and later rescheduled by an Agent remains user-originated while showing the Agent as the last modifier.  
必须区分**来源/创建者**与 **last_modified_by（最后修改者）**。例如，用户创建的日程后来被 Agent 调整时间，其来源仍是用户，同时显示 Agent 为最后修改者。

## 5. Export for AI analysis / 导出日志供 AI 分析

Allow users to export a selected time range or filtered event set as JSONL (primary machine-readable format) and a human-readable JSON/CSV summary where useful.  
允许用户按时间范围或筛选条件导出事件，主要机器可读格式为 JSONL；必要时同时提供便于阅读的 JSON/CSV 摘要。

The export should include a manifest describing the export time, schema version, filters, event count, and included workspace/device identifiers.  
导出内容应附带清单，说明导出时间、Schema 版本、筛选条件、事件数量，以及包含的工作空间/设备标识。

Before export, provide a preview and privacy controls. Redact credentials, access tokens, secrets, private keys, and other sensitive values by default. Do not export chat transcripts or cross-channel OpenClaw conversations: D-020 keeps GNX chat content isolated. Include only structured workspace changes and operational metadata unless the user explicitly chooses additional supported data.  
导出前必须提供预览与隐私控制。默认脱敏凭据、访问令牌、密钥、私钥及其他敏感值。不得导出聊天记录或 OpenClaw 跨通道会话：D-020 要求 GNX 聊天内容保持隔离。默认只导出结构化工作空间变更和运行元数据，除非用户明确选择其他受支持的数据。

The user initiates export and explicitly chooses what to share with an AI service. GNX must not upload logs to an external model automatically.  
日志导出由用户主动发起，并由用户明确决定是否分享给 AI 服务。GNX 不得自动将日志上传到外部模型。

## 6. Retention, integrity, and recovery / 留存、完整性与恢复

Audit events should be append-only from the application perspective. Corrections are represented by subsequent events; do not rewrite history to hide an earlier action.  
从应用层面看，审计事件应采用只追加模式。纠正通过后续事件表达，不得通过改写历史来隐藏先前操作。

Define configurable retention and storage limits before production. Preserve enough history to explain conflicts and recover prior versions; provide a clear policy for pruning old events and snapshots.  
正式发布前应定义可配置的留存期限和存储上限。历史记录必须足以解释冲突并恢复旧版本；清理旧事件和快照时应有明确策略。

Audit logging must not become a source of secrets leakage or unbounded storage growth. Large file contents should not be duplicated into logs; record hashes, paths/IDs, versions, and metadata instead.  
审计日志不得成为秘密信息泄露源，也不得无限增长。大型文件内容不应复制进日志；应记录哈希、路径/ID、版本和元数据。

## 7. Implementation sequence / 实施顺序

1. Define event schema, entity revisions, operation IDs, and durable local Outbox.  
   定义事件 Schema、实体版本、操作 ID 和本地持久化 Outbox。
2. Add revision-aware sync and conflict detection; test offline edits and reconnect scenarios.  
   增加基于版本的同步与冲突检测；测试离线编辑和重新联网场景。
3. Build conflict review and resolution UI with recoverable snapshots.  
   构建冲突查看与解决界面，并支持保留可恢复快照。
4. Build Activity History timeline and event detail view.  
   构建操作历史时间线与事件详情页。
5. Add filtered JSONL export, preview, redaction, and explicit AI handoff.  
   增加筛选式 JSONL 导出、预览、脱敏及由用户明确触发的 AI 分析交接。
6. Add retention, integrity checks, and multi-device concurrency tests.  
   增加留存策略、完整性检查和多设备并发测试。

These are product and architecture requirements. They do not imply that the features are already implemented.  
以上内容属于产品与架构要求，并不表示相关功能已经实现。

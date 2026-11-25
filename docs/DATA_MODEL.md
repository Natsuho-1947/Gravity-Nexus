# Data Model — Conceptual Baseline
# 数据模型 — 概念基线

This document describes domain concepts, not finalized SQL schemas. IDs should be stable UUIDs unless a verified platform constraint requires otherwise.  
本文描述的是领域概念，并非最终 SQL Schema。除非经过验证的平台限制要求采用其他方案，否则 ID 应使用稳定的 UUID。

## 1. Core entities / 核心实体

### User and Device / 用户与设备

- User: workspace owner and policy authority.  
  User：工作空间所有者，也是权限策略的最终决定者。
- Device: paired client identity, platform, capabilities, last-seen state, credential reference, and revocation status.  
  Device：已配对客户端的身份、平台、能力、最近在线状态、凭证引用和撤销状态。

### CalendarEvent / 日历事件

- id, title, description  
  事件 ID、标题和描述
- start_at, end_at, timezone  
  开始时间、结束时间和时区
- location name, address, latitude/longitude when available  
  地点名称、地址，以及可用时的经纬度
- status (proposed, confirmed, cancelled)  
  状态（提议中、已确认、已取消）
- source proposal/session/task references  
  来源提案、会话或任务的引用
- version, created_at, updated_at  
  版本号、创建时间和更新时间
- modified_by (user or agent/provider identity)  
  修改者（用户或 Agent/Provider 身份）

### Task / 任务

- id, title, description, status  
  任务 ID、标题、描述和状态
- priority, due_at, parent_task_id  
  优先级、截止时间和父任务 ID
- assigned_agent/provider (optional)  
  分配的 Agent/Provider（可选）
- approval state, result references  
  审批状态和结果引用
- version and provenance fields  
  版本号和来源信息字段

### File and Folder / 文件与文件夹

- id, parent_id, name, MIME type, size  
  文件 ID、父目录 ID、名称、MIME 类型和大小
- storage object key, content hash  
  存储对象键和内容哈希
- current version, owner, access policy  
  当前版本、所有者和访问策略
- sync-folder membership and device availability  
  所属同步文件夹及设备可用状态
- timestamps and provenance  
  时间戳和来源信息

### FileVersion / 文件版本

- id, file_id, version number  
  版本 ID、文件 ID 和版本号
- object key, content hash, size  
  对象键、内容哈希和大小
- created_by, created_at  
  创建者和创建时间
- optional change summary  
  可选的变更摘要

### AgentProvider / AgentSession / Agent Provider 与会话

- provider ID, adapter type, capabilities, connection status  
  Provider ID、适配器类型、能力和连接状态
- session ID, provider session reference, title  
  会话 ID、Provider 会话引用和标题
- optional workspace context references  
  可选的工作空间上下文引用
- provider history remains external unless imported  
  除非明确导入，否则 Provider 历史记录仍保留在外部

### AgentTask / Agent 任务

- id, provider ID, provider task reference  
  任务 ID、Provider ID 和 Provider 任务引用
- requesting session, task description  
  发起请求的会话和任务描述
- status, idempotency key, timestamps  
  状态、幂等键和时间戳
- requested permissions, approval reference  
  请求的权限和审批引用
- output artifact references and error details  
  输出产物引用和错误详情

### Approval / 审批记录

- id, requester, action type, human-readable summary  
  审批 ID、请求者、操作类型和面向用户的摘要
- affected record/resource references  
  受影响记录或资源的引用
- requested scopes, risk level, expiry  
  请求的权限范围、风险等级和过期时间
- decision (pending, approved, rejected, expired)  
  决策状态（待处理、已批准、已拒绝、已过期）
- decided_by, decided_at  
  决策者和决策时间

### SyncJob / 同步任务

- id, file/folder, source and destination device  
  同步任务 ID、文件/文件夹、源设备和目标设备
- direction, status, bytes transferred  
  同步方向、状态和已传输字节数
- retry count, checkpoint, error  
  重试次数、检查点和错误信息
- expected and observed content hashes  
  预期内容哈希和实际观测到的内容哈希

### AuditEntry / 审计条目

- actor, action, target, timestamp  
  操作者、操作、目标和时间戳
- request/operation ID, result  
  请求/操作 ID 和结果
- before/after version references  
  变更前后的版本引用
- avoid storing secrets or unnecessary personal content  
  避免保存密钥或不必要的个人内容

## 2. Provenance and concurrency / 来源追踪与并发控制

Every important mutation should record:  
每次重要的数据变更都应记录：

- `modified_by`: user, system, or provider/agent identity  
  `modified_by`：修改者身份，可以是用户、系统或 Provider/Agent。
- `version`: monotonically increasing record version  
  `version`：单调递增的记录版本号。
- `updated_at`  
  `updated_at`：更新时间。
- `operation_id`: stable idempotency/correlation ID  
  `operation_id`：稳定的幂等/关联 ID。

Use optimistic concurrency (for example, If-Match/version preconditions). If a user's manual edit races with an agent proposal, reject or surface the conflict; do not silently overwrite the user's change.  
采用乐观并发控制（例如 If-Match 或版本前置条件）。如果用户手动编辑与 Agent 提案发生竞争，应拒绝其中一方的写入或明确展示冲突，不得静默覆盖用户修改。

## 3. Calendar synchronization mapping / 日历同步映射

GNX Calendar is the canonical source. A separate mapping record should associate:  
GNX Calendar 是权威数据源。应使用独立的映射记录关联以下信息：

- GNX event ID  
  GNX 事件 ID
- external system event ID  
  外部系统事件 ID
- external calendar/account identifier  
  外部日历/账户标识
- last synchronized version/time  
  最近一次同步的版本和时间
- sync direction/status and last error  
  同步方向、状态和最近一次错误

Handle duplicate creation, deletion semantics, permission loss, and two-sided edits explicitly. System calendar is a synchronized projection, not the authority.  
必须明确处理重复创建、删除语义、权限丢失和双向编辑。系统日历是同步后的投影，不是权威数据源。

## 4. File synchronization / 文件同步

File content is stored on the Storage Node; the database tracks metadata and versions. Synchronization must support incremental changes, resumable transfers, integrity checks, offline queues, and conflict copies or user-mediated resolution.  
文件内容保存在 Storage Node，数据库负责跟踪元数据和版本。同步机制必须支持增量变更、断点续传、完整性校验、离线队列，以及冲突副本或由用户介入的冲突解决流程。

## 5. Conversation linkage / 对话关联

A calendar event or task may link to an AgentSession, AgentTask, or source message reference. Do not copy full provider conversation histories into GNX by default.  
日历事件或任务可以关联 AgentSession、AgentTask 或来源消息引用。默认情况下，不得将 Provider 的完整对话历史复制到 GNX。

## 6. Schema evolution / Schema 演进

Use explicit schema migrations and versioned API/event contracts. Back up before migrations involving real user data. Never run destructive migrations automatically against production data.  
使用明确的 Schema 迁移和带版本的 API/事件契约。涉及真实用户数据的迁移前必须备份。绝不得自动对生产数据执行破坏性迁移。

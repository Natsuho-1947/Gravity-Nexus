# Security, Privacy, and Permissions
# 安全、隐私与权限

## 1. Security posture / 安全立场

GNX is a personal-data workspace. Its default posture is least privilege, user visibility, explicit consent, and reversible operations where possible.  
GNX 是一个个人数据工作空间。默认安全原则是最小权限、用户可见、明确同意，并尽可能保证操作可撤销。

## 2. Identity and device trust / 身份与设备信任

- Pair devices explicitly.  
  明确执行设备配对。
- Give each device a revocable credential.  
  为每台设备分配可撤销的凭证。
- Support session expiry and credential rotation.  
  支持会话过期和凭证轮换。
- Avoid shared long-lived secrets embedded in clients.  
  避免在客户端内嵌共享的长期有效密钥。
- Require re-authentication for sensitive actions where appropriate.  
  对敏感操作，在适当情况下要求重新验证身份。

## 3. Agent permissions / Agent 权限

Agents receive scoped, time-bounded capabilities rather than broad account access. Example scopes:  
Agent 应获得范围受限、具有时效性的能力，而不是宽泛的账户访问权限。权限范围示例：

- `calendar:read`  
  读取日历。
- `calendar:propose`  
  提出日历变更建议。
- `calendar:write` (approval-gated)  
  写入日历（必须经过审批）。
- `files:list` within approved roots  
  在获批目录范围内列出文件。
- `files:read` specific approved items  
  读取指定且已获批的文件。
- `files:write` to an approved destination (approval-gated)  
  写入获批目标位置（必须经过审批）。
- `tasks:read` / `tasks:propose` / `tasks:update`  
  读取任务 / 提出任务建议 / 更新任务。
- `agent:delegate` (requires user approval per delegation)  
  委派给其他 Agent（每次委派均需用户批准）。

Do not give an agent unrestricted filesystem access, database credentials, or the ability to grant itself permissions.  
不得向 Agent 提供不受限制的文件系统访问权限、数据库凭证，或允许其自行授予权限的能力。

## 4. Approval and high-impact actions / 审批与高影响操作

Require clear user confirmation before:  
执行以下操作前，必须获得用户明确确认：

- Invoking another agent.  
  调用其他 Agent。
- Creating, editing, or deleting important calendar events.  
  创建、修改或删除重要日历事件。
- Overwriting or deleting files.  
  覆盖或删除文件。
- Sending content to external recipients or services.  
  向外部收件人或服务发送内容。
- Publishing, purchasing, or making commitments on the user's behalf.  
  代表用户发布内容、购买商品或作出承诺。
- Changing access permissions, credentials, or security settings.  
  修改访问权限、凭证或安全设置。

Show what will happen, which data is involved, and which agent/service will receive it. Approval should be specific to the action and scope.  
界面必须展示将要执行的操作、涉及的数据，以及接收数据的 Agent/服务。用户的批准必须针对具体操作和权限范围。

## 5. Secrets and sensitive data / 密钥与敏感数据

- Never commit API keys, access tokens, passwords, private keys, cookies, or real personal records.  
  绝不将 API Key、访问 Token、密码、私钥、Cookie 或真实个人记录提交到仓库。
- Keep server secrets in a secure secret store or protected environment configuration.  
  将服务端密钥保存在安全的密钥存储或受保护的环境配置中。
- Provide only sanitized example configuration.  
  只提供经过脱敏的示例配置。
- Redact secrets from logs and crash reports.  
  在日志和崩溃报告中隐藏密钥。
- Minimize personal data sent to external providers.  
  尽量减少发送给外部 Provider 的个人数据。
- Do not use real user data in tests or fixtures.  
  测试和 Fixture 中不得使用真实用户数据。

## 6. File safety / 文件安全

- Restrict agents to explicitly authorized directories and operations.  
  将 Agent 的访问范围限制在明确授权的目录和操作内。
- Validate paths and prevent traversal outside approved roots.  
  校验文件路径，防止访问越过获批目录边界。
- Verify content hashes after transfers.  
  文件传输后校验内容哈希。
- Preserve recoverable versions before destructive replacement.  
  执行破坏性替换前，保留可恢复的版本。
- Record actor and operation metadata for mutations.  
  对文件变更记录操作者和操作元数据。

## 7. Network and transport / 网络与传输

Use TLS for remote API traffic. Do not expose the Storage Node or database directly to the public internet. Remote access design remains an open decision; evaluate authenticated private networking such as Tailscale against the user's needs before choosing.  
远程 API 通信必须使用 TLS。不得将 Storage Node 或数据库直接暴露到公网。远程访问方案仍待决定，应结合用户需求评估 Tailscale 等经过身份验证的私有网络方案后再选择。

## 8. Audit and recovery / 审计与恢复

Record who/what initiated important actions, approval references, operation IDs, and before/after versions. Avoid logging full private content unless necessary. Establish tested backups and restore procedures before relying on GNX for important data.  
记录重要操作的发起者/发起方、审批引用、操作 ID，以及变更前后的版本。除非确有必要，否则避免记录完整私人内容。在依赖 GNX 保存重要数据之前，必须建立并测试备份与恢复流程。

## 9. Threat-model checkpoints / 威胁模型检查项

Before deployment, review:  
部署前必须审查以下风险：

- Device loss or theft  
  设备丢失或被盗
- Compromised agent/provider credentials  
  Agent/Provider 凭证泄露
- Malicious or misleading tool output  
  恶意或误导性的工具输出
- Prompt injection in files, messages, and external content  
  文件、消息和外部内容中的 Prompt Injection（提示词注入）
- Duplicate execution after timeouts  
  超时后发生重复执行
- Sync conflicts and accidental deletion  
  同步冲突和误删除
- Unauthorized remote access  
  未经授权的远程访问
- Backup exposure  
  备份数据泄露

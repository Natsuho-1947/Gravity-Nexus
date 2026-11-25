# Security, Privacy, and Permissions

## 1. Security posture

GNX is a personal-data workspace. Its default posture is least privilege, user visibility, explicit consent, and reversible operations where possible.

## 2. Identity and device trust

- Pair devices explicitly.
- Give each device a revocable credential.
- Support session expiry and credential rotation.
- Avoid shared long-lived secrets embedded in clients.
- Require re-authentication for sensitive actions where appropriate.

## 3. Agent permissions

Agents receive scoped, time-bounded capabilities rather than broad account access. Example scopes:
- calendar:read
- calendar:propose
- calendar:write (approval-gated)
- files:list within approved roots
- files:read specific approved items
- files:write to an approved destination (approval-gated)
- tasks:read / tasks:propose / tasks:update
- agent:delegate (requires user approval per delegation)

Do not give an agent unrestricted filesystem access, database credentials, or the ability to grant itself permissions.

## 4. Approval and high-impact actions

Require clear user confirmation before:
- Invoking another agent.
- Creating, editing, or deleting important calendar events.
- Overwriting or deleting files.
- Sending content to external recipients or services.
- Publishing, purchasing, or making commitments on the user's behalf.
- Changing access permissions, credentials, or security settings.

Show what will happen, which data is involved, and which agent/service will receive it. Approval should be specific to the action and scope.

## 5. Secrets and sensitive data

- Never commit API keys, access tokens, passwords, private keys, cookies, or real personal records.
- Keep server secrets in a secure secret store or protected environment configuration.
- Provide only sanitized example configuration.
- Redact secrets from logs and crash reports.
- Minimize personal data sent to external providers.
- Do not use real user data in tests or fixtures.

## 6. File safety

- Restrict agents to explicitly authorized directories and operations.
- Validate paths and prevent traversal outside approved roots.
- Verify content hashes after transfers.
- Preserve recoverable versions before destructive replacement.
- Record actor and operation metadata for mutations.

## 7. Network and transport

Use TLS for remote API traffic. Do not expose the Storage Node or database directly to the public internet. Remote access design remains an open decision; evaluate authenticated private networking such as Tailscale against the user's needs before choosing.

## 8. Audit and recovery

Record who/what initiated important actions, approval references, operation IDs, and before/after versions. Avoid logging full private content unless necessary. Establish tested backups and restore procedures before relying on GNX for important data.

## 9. Threat-model checkpoints

Before deployment, review:
- Device loss or theft
- Compromised agent/provider credentials
- Malicious or misleading tool output
- Prompt injection in files, messages, and external content
- Duplicate execution after timeouts
- Sync conflicts and accidental deletion
- Unauthorized remote access
- Backup exposure

# Gravity Nexus (GNX / 引枢) 隐私政策 / Privacy Policy

> **应用名称 / App Name**：Gravity Nexus（引枢）  
> **应用包名 / Bundle Name**：`Gravity_Nexus.Natsuho.huawei`  
> **开发者 / Developer**：`natsuho`  
> **生效日期 / Effective Date**：2026-12-29  
> **项目仓库 / Repository**：<https://github.com/Natsuho-1947/Gravity-Nexus>

---

## 中文版（Chinese）

### 1. 总则
欢迎使用 **Gravity Nexus（引枢，以下简称“GNX”）**。我们坚持**本地优先（Local-First）**与**用户拥有数据**的原则：开发者不运营用于收集、出售或追踪您个人信息的中心化后台服务器，也不接入任何第三方广告或统计分析 SDK。

本隐私政策用于向您说明 GNX 在 HarmonyOS 设备上如何收集、使用、存储、保护您的信息，以及您享有的权利。首次启动时，请您在充分阅读并理解本政策及免责声明后再决定是否同意继续使用。

### 2. 我们处理的信息与权限说明
GNX 仅在您主动使用对应功能时申请并使用以下系统权限，绝不超范围采集：

| 权限名称 | 用途说明 | 是否默认必须 | 数据去向 |
| --- | --- | --- | --- |
| `ohos.permission.INTERNET` | 连接**您自行配置**的 GNX Sync 同步服务或自建 OpenClaw 网关，以及打开外部网页链接 | 仅联网功能需要 | 仅发送至您填写的服务器地址 |
| `ohos.permission.FILE_ACCESS_PERSIST` | 在您主动选择同步目录或保存文件（含 Sync 配套包解压）时保留目录访问授权 | 仅目录同步/保存功能需要 | 保留在本机沙箱及您授权的目录 |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | 在您开启跨端剪贴板/实时同步开关后，维持低功耗后台连接 | 仅开启后台同步时需要 | 仅本机运行态保活 |
| `ohos.permission.READ_CALENDAR` / `WRITE_CALENDAR` | 在您点击日程页同步按钮授权后，将 GNX 日程同步至您设备上的专属本地日历账户 `Gravity Nexus`（不读取或修改其他日历账户） | 仅开启系统日历同步时需要 | 仅本机系统日历专属账户 |
| `ohos.permission.READ_PASTEBOARD` | 在您主动开启跨端剪贴板同步后，读取剪贴板文本并在您的设备间同步 | 仅开启跨端剪贴板时需要 | 仅同步至您自行配置的 Sync 服务 |
| `ohos.permission.MICROPHONE` | 在笔记功能中录制音频备忘录（录音文件保存在应用沙箱及您主动上传的同步空间） | 仅点击录音时需要 | 本机沙箱（若开启同步则上传至您自己的 Sync 服务） |

### 3. 数据存储与共享
- **本地存储**：项目、日程、待办、笔记、思维画板、联系人、设置与操作历史均默认保存在设备应用沙箱（`gnx_store.json` 及沙箱文件目录）。
- **自托管同步**：若您主动配置了 GNX Sync 服务器地址与 Token，同步数据（文件、剪贴板、笔记、画板、日程、分享快照）仅在您的设备与**您自行控制或信任的服务器**之间传输。
- **Agent 集成**：若您主动接入自托管 OpenClaw 等 Agent 服务，仅您发送的对话与授权上下文会提交至您配置的网关地址。
- **第三方共享**：开发者不会向任何第三方出售、出租或共享您的个人信息。

### 4. 安全措施
- 建议您在跨网络自建 Sync 服务时启用 **HTTPS** 与强访问令牌（Bearer Token）。
- 临时画板分享支持可选密码（服务端采用 `scrypt` 加盐哈希校验）与有效期自动销毁（TTL 物理清理）。
- 应用默认不收集崩溃上报遥测数据。

### 5. 您的权利与数据管理
您可以随时通过以下方式管理个人数据：
- **随时撤回权限**：前往系统「设置 → 应用 → Gravity Nexus → 权限」关闭任意系统权限。
- **重新查看协议**：前往应用内「设置 → 关于软件」随时重新查看本隐私政策与免责声明。
- **删除本地数据**：在应用内删除笔记/文件/日程，或卸载应用以清除沙箱内全部本地数据。
- **删除服务端数据**：如使用自建 GNX Sync，可直接清理服务器上的 `backend-data` 目录或调用对应删除接口。

### 6. 未成年人保护
GNX 面向一般生产力与个人工作空间使用场景，不专门面向 14 周岁以下未成年人提供服务，也不主动收集未成年人个人信息。

### 7. 免责声明要点
- GNX 提供的 AI 建议、日程提案与跨端同步辅助功能仅供参考，重要日程与数据变更须由用户自行核对确认。
- 自建服务器网络配置、HTTPS 证书管理、数据备份与账号凭证保管均由用户自行负责。
- 本软件按“现状（AS IS）”提供，开发者不对因网络中断、第三方网关异常、未及时备份或误操作导致的数据损失承担责任。

### 8. 政策更新与联系方式
如本政策发生重大变更，我们将更新本文档的生效日期并在应用内提示重新确认。  
如有隐私疑问或建议，请通过 GitHub Issues 联系我们：<https://github.com/Natsuho-1947/Gravity-Nexus/issues>

---

## English Version

### 1. Overview
Welcome to **Gravity Nexus (GNX)**. GNX is built on **local-first** and **user-owned data** principles. The developer does not operate a centralized server to collect, track, or sell your personal information, and integrates no third-party advertising or analytics SDKs.

This Privacy Policy explains how GNX handles information and permissions on HarmonyOS devices. On first launch, please read and understand this policy and the disclaimer before choosing to proceed.

### 2. Permissions & Data Processed
GNX requests and uses the following permissions strictly when you actively use the corresponding feature:

| Permission | Purpose | Required by Default | Destination |
| --- | --- | --- | --- |
| `ohos.permission.INTERNET` | Connect to **your self-configured** GNX Sync backend or OpenClaw gateway, and open external web links | Only for network features | Only your configured server |
| `ohos.permission.FILE_ACCESS_PERSIST` | Retain access to user-selected sync folders and export destinations (including unpacking Sync companion packages) | Only for folder sync / export | Local sandbox & user-selected folder |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | Maintain low-power background connection when real-time clipboard/sync is enabled | Only when background sync is enabled | Local runtime keep-alive |
| `ohos.permission.READ_CALENDAR` / `WRITE_CALENDAR` | After you explicitly tap sync and grant permission, sync GNX schedules into the dedicated local `Gravity Nexus` calendar account (never reads or alters other calendar accounts) | Only for system calendar sync | Local dedicated calendar account |
| `ohos.permission.READ_PASTEBOARD` | Read clipboard text when cross-device clipboard sync is explicitly enabled | Only when clipboard sync is enabled | Only your configured Sync backend |
| `ohos.permission.MICROPHONE` | Record meeting audio memos in Notes | Only when recording audio | Local sandbox (or your Sync backend if enabled) |

### 3. Storage & Third-Party Sharing
- **Local storage**: Projects, schedules, tasks, notes, mind boards, contacts, settings, and activity logs are stored locally inside the app sandbox by default.
- **Self-hosted sync**: If you configure a GNX Sync URL and token, synced files, clipboard items, notes, boards, schedules, and temporary share snapshots travel only between your devices and **the server you control or trust**.
- **Agent integrations**: When you explicitly configure an OpenClaw or other self-hosted agent endpoint, only the messages and context you choose to send are forwarded to that endpoint.
- **No selling or tracking**: The developer does not sell, rent, or share personal information with third parties.

### 4. Security
- We recommend enabling **HTTPS** and strong Bearer tokens when exposing self-hosted Sync backends across networks.
- Temporary board shares support optional passwords (verified server-side with `scrypt` + timing-safe comparison) and TTL-based deletion.
- No telemetry or crash-analytics SDK is bundled.

### 5. Your Rights
- **Revoke permissions**: Manage permissions anytime in HarmonyOS `Settings → Apps → Gravity Nexus → Permissions`.
- **Re-read policies**: Reopen this Privacy Policy and the Disclaimer anytime inside the app at `Settings → About`.
- **Delete data**: Delete items directly in the app, uninstall GNX to remove sandbox data, or clean your self-hosted Sync `backend-data` directory.

### 6. Children's Privacy
GNX is a general productivity workspace and does not knowingly collect personal information from children under 14.

### 7. Disclaimer
- AI suggestions, schedule proposals, and sync helpers are for reference; users remain responsible for reviewing and confirming consequential changes.
- Users are responsible for securing, configuring, and backing up their own self-hosted servers, certificates, and access tokens.
- The software is provided "AS IS", without warranties of any kind.

### 8. Updates & Contact
Material updates will revise the effective date at the top of this document and prompt re-confirmation in-app when required.  
For privacy questions or feedback, please open an issue at: <https://github.com/Natsuho-1947/Gravity-Nexus/issues>

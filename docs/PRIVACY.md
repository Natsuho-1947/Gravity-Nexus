# Gravity Nexus (GNX / 引枢) 隐私政策 / Privacy Policy

> **应用名称 / App Name**：Gravity Nexus（引枢）  
> **应用包名 / Bundle Name**：`Gravity_Nexus.Natsuho.huawei`  
> **开发者 / Developer**：`natsuho`  
> **生效日期 / Effective Date**：2026-12-29  
> **项目主页 / Project Home**：<https://github.com/Natsuho-1947/Gravity-Nexus>

---

## 中文版（Chinese）

### 1. 总则
欢迎使用 **Gravity Nexus（引枢，以下简称“GNX”）**。我们坚持**本地优先（Local-First）**与**用户拥有数据**的原则：默认将您的数据保存在设备沙箱内，不含广告，也不接入任何第三方统计分析 SDK。

本隐私政策用于向您说明 GNX 在 HarmonyOS 设备上如何处理信息与权限、数据会传输至哪些您所选择的服务，以及您享有的权利。首次启动时，请您在充分阅读并理解本政策及免责声明后再决定是否同意继续使用。

### 2. 我们处理的信息与权限说明
GNX 仅在您主动使用对应功能时申请并使用以下系统权限，绝不超范围采集：

| 权限名称 | 用途说明 | 是否默认必须 | 数据去向 |
| --- | --- | --- | --- |
| `ohos.permission.INTERNET` | 连接您自行配置或订阅授权的同步服务、AI Agent / Harness 与端侧执行端，以及打开外部网页链接 | 仅联网功能需要 | 仅发送至您选择并授权的服务端或自有执行端 |
| `ohos.permission.FILE_ACCESS_PERSIST` | 在您主动选择同步目录或保存文件（含 Sync 配套包解压）时保留目录访问授权 | 仅目录同步/保存功能需要 | 保留在本机沙箱及您授权的目录 |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | 在您开启跨端剪贴板/实时同步开关后，维持低功耗后台连接 | 仅开启后台同步时需要 | 仅本机运行态保活 |
| `ohos.permission.READ_CALENDAR` / `WRITE_CALENDAR` | 在您点击日程页同步按钮授权后，将 GNX 日程同步至您设备上的专属本地日历账户 `Gravity Nexus`（不读取或修改其他日历账户） | 仅开启系统日历同步时需要 | 仅本机系统日历专属账户 |
| `ohos.permission.READ_PASTEBOARD` | 在您主动开启跨端剪贴板同步后，读取剪贴板文本并在您的设备间同步 | 仅开启跨端剪贴板时需要 | 仅同步至您选择并授权的同步服务 |
| `ohos.permission.MICROPHONE` | 在笔记功能中录制音频备忘录（录音文件保存在应用沙箱及您主动开启的同步空间） | 仅点击录音时需要 | 本机沙箱（若开启同步则传输至您选择的同步服务） |

### 3. 数据存储与共享
- **默认本地存储**：项目、日程、待办、笔记、思维画板、联系人、设置与操作历史默认保存在设备应用沙箱（`gnx_store.json` 及沙箱文件目录）。
- **同步与协作服务**：当您启用同步功能时，数据（文件、剪贴板、笔记、画板、日程、分享快照及共享会话记录）仅传输至**您自行配置或订阅授权的服务端**，包括自建 GNX Sync、企业私有部署节点，或您启用的官方云端加密同步服务。
- **AI Agent 与端侧执行端**：当您主动接入 AI 能力时，仅您发送的对话与授权上下文会传输至您选择的 Agent 服务或自有设备执行端（如 OpenClaw、官方订阅 Harness，以及您个人设备上授权连接的 Antigravity、Codex、DeepSeek Harness 等工具）。使用第三方模型或工具时，相关数据亦遵循对应服务方各自的隐私政策。
- **不出售个人信息**：我们不会向任何无关第三方出售、出租或用于广告画像共享您的个人信息。

### 4. 安全措施
- 建议您在跨网络自建 Sync 服务时启用 **HTTPS** 与强访问令牌（Bearer Token）。
- 官方订阅云端同步与企业私有部署按账号/工作空间实施数据隔离，支持加密传输与访问鉴权。
- 临时画板分享支持可选密码（服务端采用 `scrypt` 加盐哈希校验）与有效期自动销毁（TTL 物理清理）。
- 应用默认不接入第三方广告或统计遥测 SDK。

### 5. 您的权利与数据管理
您可以随时通过以下方式管理个人数据：
- **随时撤回权限**：前往系统「设置 → 应用 → Gravity Nexus → 权限」关闭任意系统权限。
- **重新查看协议**：前往应用内「设置 → 关于软件」随时重新查看本隐私政策与免责声明。
- **删除本地数据**：在应用内删除笔记/文件/日程，或卸载应用以清除沙箱内全部本地数据。
- **删除服务端数据**：如使用自建 GNX Sync，可直接清理服务器上的 `backend-data` 目录或调用对应删除接口；如使用企业或官方订阅服务，可通过对应管理后台或联系支持申请导出/注销删除。

### 6. 未成年人保护
GNX 面向一般生产力与个人/团队工作空间使用场景，不专门面向 14 周岁以下未成年人提供服务，也不主动收集未成年人个人信息。

### 7. 免责声明要点
- GNX 提供的 AI 建议、日程提案、自动化编排与跨端同步辅助功能仅供参考，重要日程与数据变更须由用户自行核对确认。
- 自建服务器网络配置、HTTPS 证书管理、数据备份与第三方工具登录凭证保管均由用户自行负责。
- 本软件按“现状（AS IS）”提供，开发者不对因网络中断、第三方网关或模型异常、未及时备份或误操作导致的数据损失承担责任。

### 8. 政策更新与联系方式
如本政策发生重大变更，我们将更新本文档的生效日期并在应用内提示重新确认。  
如有隐私疑问、数据请求或建议，请通过项目主页与问题反馈联系我们：<https://github.com/Natsuho-1947/Gravity-Nexus/issues>

---

## English Version

### 1. Overview
Welcome to **Gravity Nexus (GNX)**. GNX is built on **local-first** and **user-owned data** principles: data stays inside the device sandbox by default, with no ads and no third-party analytics SDKs.

This Privacy Policy explains how GNX handles permissions and information on HarmonyOS devices, where data flows when you enable sync or AI features, and how you can exercise your rights. On first launch, please read and understand this policy and the disclaimer before choosing to proceed.

### 2. Permissions & Data Processed
GNX requests and uses the following permissions strictly when you actively use the corresponding feature:

| Permission | Purpose | Required by Default | Destination |
| --- | --- | --- | --- |
| `ohos.permission.INTERNET` | Connect to your configured or subscribed sync backend, AI Agent / Harness, or device Runner, and open external web links | Only for network features | Only the endpoint or Runner you choose and authorize |
| `ohos.permission.FILE_ACCESS_PERSIST` | Retain access to user-selected sync folders and export destinations (including unpacking Sync companion packages) | Only for folder sync / export | Local sandbox & user-selected folder |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | Maintain low-power background connection when real-time clipboard/sync is enabled | Only when background sync is enabled | Local runtime keep-alive |
| `ohos.permission.READ_CALENDAR` / `WRITE_CALENDAR` | After you explicitly tap sync and grant permission, sync GNX schedules into the dedicated local `Gravity Nexus` calendar account (never reads or alters other calendar accounts) | Only for system calendar sync | Local dedicated calendar account |
| `ohos.permission.READ_PASTEBOARD` | Read clipboard text when cross-device clipboard sync is explicitly enabled | Only when clipboard sync is enabled | Only your selected sync backend |
| `ohos.permission.MICROPHONE` | Record meeting audio memos in Notes | Only when recording audio | Local sandbox (or your selected sync backend if enabled) |

### 3. Storage & Third-Party Sharing
- **Local storage by default**: Projects, schedules, tasks, notes, mind boards, contacts, settings, and activity logs are stored locally inside the app sandbox by default.
- **Sync & collaboration services**: When sync is enabled, files, clipboard items, notes, boards, schedules, share snapshots, and shared session records travel only to **the backend you configure or subscribe to**—including self-hosted GNX Sync, enterprise private nodes, or official encrypted cloud sync services.
- **AI Agents & device Runners**: When AI features are enabled, only the messages and authorized context you choose to send are forwarded to the Agent service or your own device Runner (such as OpenClaw, the official Harness, or user-authorized local tools like Antigravity, Codex, and DeepSeek Harness). Third-party models and tools remain governed by their respective providers' privacy policies.
- **No selling or ad tracking**: We do not sell, rent, or share personal information with unrelated third parties for advertising or profiling.

### 4. Security
- We recommend enabling **HTTPS** and strong Bearer tokens when exposing self-hosted Sync backends across networks.
- Official cloud sync and enterprise deployments enforce account/workspace isolation, encrypted transport, and authenticated access.
- Temporary board shares support optional passwords (verified server-side with `scrypt` + timing-safe comparison) and TTL-based deletion.
- No advertising or third-party analytics SDK is bundled.

### 5. Your Rights
- **Revoke permissions**: Manage permissions anytime in HarmonyOS `Settings → Apps → Gravity Nexus → Permissions`.
- **Re-read policies**: Reopen this Privacy Policy and the Disclaimer anytime inside the app at `Settings → About`.
- **Delete data**: Delete items directly in the app, uninstall GNX to remove sandbox data, clean your self-hosted Sync `backend-data` directory, or manage/delete data via your enterprise or official subscription portal.

### 6. Children's Privacy
GNX is a general productivity workspace and does not knowingly collect personal information from children under 14.

### 7. Disclaimer
- AI suggestions, schedule proposals, automations, and sync helpers are for reference; users remain responsible for reviewing and confirming consequential changes.
- Users are responsible for securing, configuring, and backing up their own self-hosted servers, certificates, and third-party tool credentials.
- The software is provided "AS IS", without warranties of any kind.

### 8. Updates & Contact
Material updates will revise the effective date at the top of this document and prompt re-confirmation in-app when required.  
For privacy questions, data requests, or feedback, please visit our project home & issue tracker: <https://github.com/Natsuho-1947/Gravity-Nexus/issues>

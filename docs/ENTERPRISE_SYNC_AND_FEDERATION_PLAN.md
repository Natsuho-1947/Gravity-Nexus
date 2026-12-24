# GNX Sync 企业级多租户隔离与跨服分享规划

> **状态**：已归纳，暂缓实施（优先完成个人版与稳定性收尾，随后按分期清单推进）  
> **记录日期**：2026-12-24

---

## 1. 优先级决策

- **当前主线**：优先完成个人版体验与稳定性（含临时画板分享 `PR #58`、Issue #53 偶发编译崩溃与 warning 清理）。
- **本规划定位**：基于现有 `backend/platform/` 多工作空间底座的增量演进蓝图，不阻塞个人版发布，后续按本文分期逐项落地。

---

## 2. 现有可复用底座

仓库已提前具备关键隔离能力，企业版无需推倒重写：

- **`backend/platform/workspaces.js`**：已按 `workspaceId` 将 `fileStore`、`clipboardStore`、`noteStore`、`shareStore` 与 `devices` 物理隔离在 `<DATA_DIR>/workspaces/<workspaceId>/` 下。
- **`backend/platform/entitlements.js`**：已支持 HMAC-SHA256 签名凭证（`gnx_sub_<payload>.<sig>`），内置 `wid`（workspaceId）、配额与 `cloudRelay` 标志位。
- **`backend/shares/`**：已实现与 `/files` 完全隔离的临时画板分享存储、随包文件快照复制、`scrypt` 密码校验及 TTL 物理销毁。

当前企业部署若百人共用会串台，仅因尚未接入独立账号登录，所有请求共用 `host_token` 并落入 `workspaceId = 'default'`。

---

## 3. 企业版三层数据隔离模型

### 3.1 身份与凭证层
- 个人模式（默认）：单人自建 `host_token` 或登录个人账号，界面保持极简，**不显示「团队管理」栏**。
- 企业模式：每人独立账号登录，服务端签发包含 `{ orgId, userId, deviceId, role }` 的令牌（后续可拓展密码 / SSO / 企业微信·钉钉·飞书 OAuth）。

### 3.2 默认私有层（Private by Default）
以下数据严格绑定 `orgId + userId`，默认他人不可见：
- **剪贴板**：100% 私有，仅在本人多端设备间同步，绝不与同事混淆。
- **个人笔记 / 画板草稿**：按 `userId` 隔离（映射 `workspaceId = u_<userId>`）。
- **个人文件库**：独立私有空间。
- **日程与项目**：默认仅创建者本人可见。

### 3.3 显式抄送 / 分享层
- 日程、项目、画板仅在**明确抄送或分享**给指定成员或分组时，对方才会在视图中看到**被分享的那一条**（不暴露整个日历或整个项目库）。
- 权限保持极简两档：
  - `read`（默认）：只读查看/确认；
  - `collaborate`：允许协作变更状态或编辑。

---

## 4. 管理员角色与「团队管理」

- **可见性与强鉴权**：
  - 客户端仅当 `role === 'admin'` 时展示「团队管理」导航栏，普通成员完全隐藏；
  - 后端所有管理接口必须强校验 `role === 'admin'`，非管理员调用直接返回 `403`。
- **核心能力**：
  - 创建 / 禁用 / 删除成员账号，重置密码；
  - 创建与维护分组 / 部门（供抄送日程、分享项目与画板时按组选择）；
  - 查看工作空间存储配额与成员活跃设备；
  - 成员离职时一键吊销其全部 Token / 设备。
- **隐私红线**：
  - 管理员**默认不可读取**普通成员的私有剪贴板和私有笔记，仅管理账号、分组、配额与共享策略。

---

## 5. 跨不同 Sync 服务器分享（无二维码方案）

针对「A 连 A 的 Sync、B 连 B 的 Sync」且 PC 端不便扫码的场景，采用 **自描述分享卡片 + Scoped Capability Token**：

### 5.1 协议设计
发送方 A 创建分享时，A 的 Sync 生成一枚**仅对单个 `shareId` 有效**的限时令牌 `tok`（非主 Token），并封装为自描述卡片 / `.gnxshare` 文件 / 链接：

```json
{
  "format": "gnx-share-card",
  "v": 1,
  "endpoint": "https://sync-a.example.com",
  "shareId": "sh_xxx",
  "tok": "st_yyy",
  "title": "Q1 架构脑图",
  "hasPassword": true,
  "expiresAt": "2026-12-25T02:00:00.000Z"
}
```

兼容 URL 形式：`https://sync-a.example.com/public/shares/sh_xxx?tok=st_yyy`（或 `gnx://share?...`）。

### 5.2 交互流程
- **同服同事**：直接通过服务端 `inbox` 投递卡片，点击即开。
- **跨服朋友**：发送 `.gnxshare` 小卡片或链接（可经微信/飞书/邮件），B 在 GNX 中点击即可**自动匹配 `endpoint + shareId + tok`**，无需手动填服务器地址或 Token；点击「保存到我的笔记」时再落回 B 自己的 Sync。

### 5.3 关键边界与安全约束
1. **不要按「单次 HTTP 请求」销毁 `tok`**：预览、输错密码重试、加载多张图片/音频附件均会触发多次请求；`tok` 生命周期应与 `expiresAt`（TTL）及手动销毁绑定。
2. **`tok` 与访问密码职责分离**：`tok` 用于免登录跨服鉴权该单个分享包；可选密码用于防止卡片/链接被二次转发后误看。
3. **跨服信任与防滥用**：
   - 接收方打开陌生 `endpoint` 卡片前提示来源域名确认；
   - 默认仅允许 HTTPS（局域网 IP 例外）；
   - 免主 Token 的 `/public/shares/:id` 路由需独立限流，严格校验 `shareId` 与 `tok` 匹配，过期返回 `410 SHARE_EXPIRED`。
4. **公网可达性降级**：自建用户优先复用现有 `lucky/`（DDNS + HTTPS）直连；若发送方无公网地址，后续平滑接入 `cloudRelay` 中继模式（对应 `entitlements.js` 的 `cloudRelay` 标志位）。

---

## 6. 跨服联系人与双池通讯录设计

### 6.1 权威数据源原则
- **不由单个客户端独管好友数据**：否则换设备/重装 App/切换 Mac 与鸿蒙端时联系人列表会分裂。
- 权威通讯录存储在**用户自己的 Sync 服务器**上，各端客户端仅作为本地缓存与同步镜像。

### 6.2 双池隔离模型
1. **个人通讯录（`u_<userId>/` 私有隔离区）**
   - 存放手动新建的本地备注联系人（`local`）、外部跨服好友（`federated`）、个人自定义分组与拉黑名单（`blocked`）。
   - 严格私有，**同事与企业管理员均不可见**。
2. **企业组织目录（仅企业版，`orgId` 只读共享区）**
   - 同公司成员与部门树由管理员维护，员工**只读可见**，直接发起沟通或抄送，无需百人逐一手工互加好友。

### 6.3 跨服联系人数据结构（联邦句柄）
采用类似邮箱 / Matrix 的唯一联邦地址（如 `bob@sync-b.example.com`），统一兼容三种来源：

```json
{
  "id": "c_xxx",
  "kind": "federated",
  "handle": "bob@sync-b.example.com",
  "endpoint": "https://sync-b.example.com",
  "displayName": "Bob（外部协作）",
  "group": "供应商",
  "publicKey": "...",
  "trust": "verified",
  "addedAt": "2026-12-24T04:00:00.000Z"
}
```

- `kind`：`"local" | "org_member" | "federated"`（个人阶段升级时可先在 `ContactStore` 预留 `kind / handle / endpoint` 可选字段，老数据零成本兼容）。
- `trust`：`"pending" | "verified" | "blocked"`。

### 6.4 跨服添加与防骚扰握手（无二维码）
1. **发现**：用户输入 `bob@sync-b.example.com`、点击名片链接 `gnx://contact?addr=...`，或从收到的 `.gnxshare` 画板分享卡片上点击「加为联系人」；己方 Sync 请求 `https://sync-b.example.com/.well-known/gnx-profile/bob` 获取公开名片（昵称、头像、公钥、inbox 地址），**全程不暴露对方私有数据或主 Token**。
2. **确认**：己方 Sync 向对方投递 `contact.request`（附验证备注）；对方同意后双方置为 `verified` 才互通收发，拉黑置为 `blocked` 并在网关直接拦截。
3. **企业管控开关**：管理员可配置外部联邦策略（允许全部 / 仅白名单域名 / 禁止外部添加）。

---

## 7. Offline-first 与局域网 Sync 延迟投递（Store-and-Forward）

- **平时离线可用**：所有客户端保持本地优先（复用现有 `Sync.ets` Outbox 与 `NoteStore.ets` `localDirty` 机制），断网照常写笔记、排日程、记项目、画画板。
- **局域网 Sync 未连接时**：
  - 待发消息、画板分享包与数据修改安静写入本机 **Outbox 待发队列**，UI 显示「待连回 Sync 后发送」轻量标记，不丢数据、不报错打断。
  - 连回局域网 Sync 后自动按顺序排空队列（先上传附件与更新 → 再投递消息/分享），同时拉取离线期间对方投递至己方 Sync `inbox` 的内容。
- **外网实时可达性三选一**：
  1. 自建 `lucky/` DDNS + HTTPS 公网直连；
  2. 订阅/启用官方 `cloudRelay` 加密中继（平时数据仍在本地，仅跨网/离线代转）；
  3. **纯内网离线同步模式**（不暴露公网，作为高保密企业的优势卖点）。

---

## 8. 推荐分期实施顺序

- [ ] **Phase A（个人版收尾与稳定性）**：
  - [x] `PR #58` 临时画板分享（隔离快照 / 密码 / TTL 自动销毁 / 查看器缩放 / 节选跳转）
  - [x] `PR #59` 日历关联日程层级与拐弯箭头 + 聊天栏气泡引用/撤回/删除
  - [x] `PR #60` 核心持久化存储与分享客户端 `JSON.parse` 防崩溃加固
  - [ ] `Issue #53`（`es2abc Signal 11`）观察及编译 WARN / 大文件拆分评估
- [ ] **Phase B（跨服分享最小闭环）**：在 `backend/shares/` 新增免主 Token 的 `/public/shares/:id` + Scoped `tok` + `.gnxshare` 分享卡片导出与点击解析。
- [ ] **Phase C（账号隔离、通讯录同步与站内投递）**：新增 `backend/auth/`（账号/登录/设备 Token）、`contacts`（预留 `kind / handle / endpoint`）与 `inbox`，按 `u_<userId>` 隔离个人空间，复用现有 `WorkspaceRegistry`。
- [ ] **Phase D（企业管理员、组织目录与分组）**：新增 `orgId`、`role === 'admin'` 管理 API、只读组织目录、分组/部门、外部联邦域名策略、日程/项目抄送权限（`read` / `collaborate`）与管理员专属「团队管理」页面。
- [ ] **Phase E（联邦联系人与云中继）**：落地 `.well-known/gnx-profile` 握手协议与可选 `cloudRelay` 临时加密中继。

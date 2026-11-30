# 咕咕（Gugu-web）鸿蒙端技术评估报告

> 评估对象：https://github.com/Coffeiz/Gugu-web （Apache-2.0，v1.7.x，392 commits）
> 评估时间：2026-11-30
> 结论有效期：基于 main 分支当前状态；**§8 为 2.0 分支（Ningxue/n2-node-webui）重大更新，结论以 §8 为准**

---

## 0. 一句话结论

**咕咕的 Python 后端不可能也不需要搬到鸿蒙上；"鸿蒙端"的正确定位是一个「原生/Hybrid 客户端」，对接现有 REST + SSE API。** 推荐走「混合方案」：聊天/会话/设置/通知做纯原生（ArkTS），看板/画布/文件预览/终端等重 Web 交互页用 Web 组件内嵌现有 web 前端，分两阶段交付，预计 3-5 周出可用版本。

> ⚠️ **2.0 更新（见 §8）**：项目正在 `Ningxue/n2-node-webui` 分支上做 Node/TS monorepo 全量重构（后端 Python→Node 重写、统一 UI、Electron 桌面端），**且 roadmap 已明确列出「手机端（随时查看项目进展和日程安排）」为开发中方向**。鸿蒙端应对接 2.0 的 Web Host HTTP/SSE 契约，而不是 1.x Python API。

---

## 1. 项目盘点

### 1.1 架构

```
┌─ frontend/  Vue 3.5 + Vite + Pinia + vue-router + Arco Design Vue
│             （Web 工作空间 + 独立 Admin 前端，zh/en/ja i18n）
├─ backend/   Python FastAPI + PostgreSQL + Redis + Docker 沙盒
│             （Agent Loop / 工具系统 / Memory / RAG / IM 渠道 / LoopScope）
├─ loopscope/ Agent 可观测系统（独立 Collector）
└─ docs/      产品、架构、运维文档（质量很高，可直接当移植依据）
```

- 部署形态：Docker Compose / 一体化镜像，端口 9595（Web）、8000（API）
- **后端暴露标准 OpenAPI 3 schema**（`/openapi.json`），前端用 `openapi-typescript` 生成类型 —— 这是对接新客户端最重要的资产
- 协议以 **HTTP REST + SSE** 为主，无 WebSocket 强依赖（见 §3）

### 1.2 核心功能面（鸿蒙端视角的分类）

| 功能 | 归属 | 鸿蒙端是否需要碰 |
|---|---|---|
| Agent 对话（token 流式、工具轨迹、交互确认） | 后端 + 前端渲染 | **要，P0** |
| 会话管理 / 历史恢复 / 断线续看 | 后端 | **要，P0** |
| 看板（项目/阶段/任务、跨列拖拽） | 后端 + 前端交互 runtime | 要，P1（重交互） |
| 日历 / 提醒 | 后端 | 要，P1 |
| 笔记（TipTap 富文本） | 后端 | 要，P1（P0 可先降级纯文本/Markdown） |
| 文件系统 / 上传下载 | 后端 | 要，P1 |
| 无限画布（便签/关系图） | 后端 + 前端 | P2（最难移植） |
| Mermaid / KaTeX 渲染 | 前端 | 走 Web 内嵌 |
| 文件预览（PDF/Office/代码高亮） | 前端（pdfjs/docx/xlsx/pptx/CodeMirror） | 走 Web 内嵌 |
| 终端 / Shell 沙盒 | 后端 + xterm 前端 | P2（走 Web 内嵌或后置） |
| 定时任务 | 后端 | 要，P1 |
| IM 渠道（QQ/微信/飞书/TG） | **纯后端** | 不碰 |
| LoopScope 可观测 | 后端 + 独立前端 | 不碰（开发工具，Web 用） |
| Admin 后台 | 后端 + 独立前端 | 不碰（Web 用） |
| 多用户/权限/BYOK | 后端 | 只做登录 + API Key 配置 UI |

### 1.3 Web 前端依赖重量（决定哪些页"不值得"原生重写）

重依赖清单：`@arco-design/web-vue`、`gugu-interaction-runtime`（拖拽/交互）、`@tiptap/*`（富文本）、`mermaid`、`katex`、`codemirror 6`（14 门语言模式）、`pdfjs-dist`、`docx-preview`、`xlsx`、`@aiden0z/pptx-renderer`、`xterm`、`chart.js`、`@tanstack/vue-virtual`。

这些在鸿蒙侧**没有对等原生生态**，逐个原生重写不现实；它们集中在「画布、文件预览、终端、笔记编辑器」四类页面，是内嵌 Web 的最佳候选。

---

## 2. 后端 API 与协议要点（客户端对接依据）

来自 `docs/agent/09-MESSAGE-PROTOCOL.md` 与 README，均已确认：

1. **聊天流**：`POST /api/v1/agent/chat` 返回 `text/event-stream`；生成任务独立于 HTTP 请求运行，断开后任务继续，刷新后通过 `/sessions/{id}/stream` 续看（先补发快照再订阅后续事件）。
2. **SSE 帧格式**：`data: {"type":"token","content":"..."}`，事件类型含 `session_id / round_start / token / tool_call_start / tool_call_result / interaction_required / file / error / done / _cancelled` 等，带 `run_id / round_id / tool_call_id / seq` 用于排序关联。
3. **资源实时更新**：独立的 `/api/v1/live/stream`（`live-event-v1`），与聊天 token 流分离。
4. **交互协议**：危险操作确认走 `interaction_required` 事件（prompt_id + options + 一次性短期 token），客户端回传选项 token。
5. **REST 面**：OpenAPI schema 自动生成，`/docs` 可交互调试。
6. **鉴权**：多用户会话 + BYOK；客户端需要登录页 + Token 存储。

**对鸿蒙客户端的含义**：全部协议都是标准 HTTP/SSE，ArkTS 的 `http.requestInStream` + TextDecoder 可以直接消费 SSE（GNX 项目已验证同款方案，含事件排队补发、忙锁、断线重连模式，可参考其 `AgentClient.ets` 实现）。

---

## 3. 三条路线对比

### 路线 A：Web 壳（ArkUI `Web` 组件加载部署好的 Web 端）

| 维度 | 评估 |
|---|---|
| 工作量 | 1-2 天（Web 组件 + 登录态 + 返回键处理 + 离线提示） |
| 优点 | 零协议对接；功能 100% 同步；后端升级自动跟随 |
| 缺点 | 本质是浏览器；小屏上拖拽/画布/侧边栏体验差；无推送、无系统级集成；应用商店审核风险（纯网页套壳在 AppGallery 可能被拒） |
| 适用 | 快速验证、自用尝鲜 |

### 路线 B：纯原生 ArkTS 客户端

| 维度 | 评估 |
|---|---|
| 工作量 | 6-10 周+（看板/画布/富文本/文件预览全部原生重写） |
| 优点 | 最佳体验；可上分布式/卡片/推送等鸿蒙特性 |
| 缺点 | 画布（无限画布+关系线）、TipTap 富文本、Mermaid、Office 预览、终端在鸿蒙生态无现成轮子，自研成本极高；后端每次改 UI 相关协议都要双端跟 |
| 适用 | 长期旗舰端，团队投入充足时 |

### 路线 C：混合（原生壳 + Web 内嵌）✅ 推荐

| 维度 | 评估 |
|---|---|
| 工作量 | 阶段一 1-2 周（聊天+会话原生）；阶段二 2-3 周（看板/日历/文件走 Web 内嵌 + 原生导航） |
| 优点 | 高频核心路径（对话）体验原生、推送/后台可扩展；重交互页复用成熟的 web 实现；后续可逐页"原生化"迁移，不推翻重来 |
| 缺点 | 需要维护原生/Web 两套登录态共享（cookie/token 注入）；页面切换体验需调教 |
| 适用 | 大多数团队的最优解 |

---

## 4. 推荐路线图（混合方案）

### 阶段 0：准备（0.5 周，可与阶段一并行）

- 部署一套咕咕后端（Docker Compose，公网或内网穿透可达）
- 导出 `/openapi.json`，作为客户端 API 契约基线
- 决定客户端范围：首版砍掉画布、终端、LoopScope、Admin

### 阶段一：原生对话客户端（1-2 周）

- 登录 + Token 持久化（Refresh 机制）
- 会话列表 / 新建 / 切换
- **聊天页**：SSE 流式渲染（token 增量、工具轨迹折叠、`interaction_required` 确认卡片、错误/取消态）
- 断线续看（`/sessions/{id}/stream` 快照补发逻辑）
- Markdown 基础渲染（代码块高亮可先用 RichText + 简易着色，Mermaid 后置）
- 设置页：服务器地址、BYOK Provider 配置

### 阶段二：工作空间 Hybrid 化（2-3 周）

- 原生导航壳（Tab/侧栏）+ 系统级返回、深色模式、推送预留
- 看板 / 日历 / 文件库 / 笔记：`Web` 组件内嵌 web 前端对应路由
  - 登录态注入：原生侧取 token 后 `runJavaScript` 注入 cookie/localStorage
  - 需要后端配合一点 CORS/同源策略检查（同域部署则无此问题）
- 拍照/相册上传对接原生 `picker`，通过 URL 传给 Web 组件或直传后端附件接口

### 阶段三（可选，长期）：逐页原生化

按使用频率迁移：日历 → 看板 → 文件 → 笔记。画布和终端建议长期保留 Web 内嵌。

---

## 5. 关键技术映射表

| Web 侧 | 鸿蒙对应方案 | 难度 |
|---|---|---|
| axios + REST | `@kit.NetworkKit` http / `@ohos.net.http` | 低 |
| SSE（EventSource） | `http.requestInStream` + TextDecoder 逐 chunk 解析 `data:` 帧 | 中（有成熟参考实现） |
| OpenAPI codegen | `openapi.json` → 手写/半自动生成 ArkTS 接口层（无现成 ArkTS codegen，可写转换脚本） | 低-中 |
| SSE 断线续看 | 同 requestInStream；快照补发是纯业务逻辑，照协议文档实现 | 中 |
| vue-i18n（zh/en/ja） | ArkTS `LocalizationKit` / 自建资源表（首版可只做 zh） | 低 |
| Mermaid/KaTeX/Office 预览 | `Web` 组件内嵌（无原生等价物） | 低（借 Web） |
| TipTap 富文本 | 首版 TextInput + Markdown；完整版走 Web 内嵌 | 中 |
| 看板拖拽 | 原生可做（ArkUI drag），但建议先 Web 内嵌 | 高 |
| 推送通知 | Push Kit（需上架/签名配置） | 中 |
| 文件上传下载 | `@kit.CoreFileKit` picker + http multipart | 低 |

---

## 6. 风险清单

1. **API 稳定性**：咕咕是活跃个人项目（392 commits），API 无版本冻结承诺。客户端应只依赖 `/api/v1/*` 稳定层，并以 OpenAPI schema 做契约测试；跟 main 分支需定期回归。
2. **AppGallery 审核**：Web 壳类应用有过审风险；混合方案 + 足量原生功能可显著降低风险。若仅自用 sideload 则无此问题。
3. **登录态同步**：原生/Web 双栈 token 共享是混合方案最大的工程坑，建议后端加一个"一次性握手码"接口（原生获取后 Web 端兑换），比 cookie 注入干净。这需要朋友在后端做小改动。
4. **小屏适配**：现有 web 端是桌面优先设计，手机宽度下看板/画布可用性未知，内嵌前先在手机浏览器实测。
5. **BYOK 密钥安全**：客户端本地存 token/Key 需用 HarmonyOS 安全存储（`@ohos.security.asset` 或 HUKS 加密落盘），不能明文 preferences。
6. **协议中的兼容事件**：SSE 里仍有 `_new_round`、`_cancelled` 等下划线旧事件名，客户端要按协议文档同时兼容新旧名。

---

## 7. 工作量与人力估算

| 方案 | 估算 | 备注 |
|---|---|---|
| A. Web 壳 | 1-2 人日 | |
| C-阶段一（原生聊天） | 5-10 人日 | 有 SSE 参考实现可再压缩 |
| C-阶段二（Hybrid 工作空间） | 10-15 人日 | 含联调 |
| B. 纯原生全功能 | 30-50 人日 | 不含画布/终端的完美还原 |

前置技能：ArkTS/ArkUI、HTTP/SSE、FastAPI 接口调试。后端仅需极小配合（握手码接口，可选）。

---

## 附：对朋友的三条直接建议

1. **别动后端**。咕咕后端架构（渠道适配、Agent Loop、沙盒）与端无关，直接复用。
2. **把 `/openapi.json` 和 `09-MESSAGE-PROTOCOL.md` 当作客户端对接的唯一事实源**，不要读 Vue 代码反推协议。
3. **首版范围收窄到「聊天 + 会话 + 通知」**，这是手机端 80% 的使用场景；看板画布这类桌面场景让 Web 端继续承担。

---

## 8. 重大更新：2.0 分支 `Ningxue/n2-node-webui`（2026-11-30 补充）

> 本节基于分支 `Ningxue/n2-node-webui`（最新提交 2026-11-29，日更十余次，活跃开发中）。
> **此前 §0-§7 基于 main（1.x），本节结论优先级更高。**

### 8.1 2.0 在做什么：Node/TS monorepo 全量重构

新架构（分支 README 已明确写出）：

```
apps/
├── ui/           Web、Desktop 与 Admin 统一界面（Vue 3）
├── web-host/     Node/Fastify Web 服务（HTTP/SSE 对外）
└── desktop/      Electron 45 主进程、IPC 与本地 Core Host（sidecar）
packages/         @gugu/* 15 个子包
├── core/         业务服务与 Agent Runtime（后端重写主体）
├── auth / users / database(Kysely) / gateway(IM 接入)
├── desktop-contracts  ← 桌面端与 Core 的正式契约层
└── fs / sandbox / scheduler / search / email / log / loopscope / charts / cli
backend/          历史 Python 后端（经 compat/core-python 兼容层保留，过渡期）
```

关键设计：

- **一套 Core 业务 API，两个宿主**：Web UI 走 HTTP/SSE 调 Web Host；Desktop UI 走 Electron IPC 调本地 Core。身份、存储、运行环境由宿主注入。
- **数据库双轨**：Kysely 统一类型化表访问；Web Host 注入 PostgreSQL，Desktop 注入 SQLite。
- **桌面端把整个 Node 后端打包为本地 sidecar**（Windows 安装包已产出：安装器/托盘/自动更新/Shell 审批链路）。
- QQ 等 IM gateway 也在重写为 Node（`dist/platforms/qq/sender.js`）。

### 8.2 Roadmap 中已明确手机端

| 状态 | 方向 | 说明 |
|---|---|---|
| 🚧 开发中 | **手机端** | **"随时查看项目进展和日程安排"** |
| 🚧 开发中 | 桌面端 | 更方便地编辑本地文件，操作系统功能 |
| 🧪 实验性 | 子 Agent 系统 | 提升上下文质量和任务执行效率 |

**鸿蒙端与官方 roadmap 完全同向**——做鸿蒙客户端不是"额外负担"，正是他们规划中的手机端形态之一。

### 8.3 对鸿蒙端方案的影响

| 议题 | 1.x（main） | 2.0（N2 分支） | 对鸿蒙端的影响 |
|---|---|---|---|
| 后端语言 | Python/FastAPI | Node/Fastify（Core 重写） | 鸿蒙客户端无感知（仍走 HTTP/SSE），但 **API 契约会换血**，不能拿 1.x 的 OpenAPI 当基线 |
| API 契约 | `/openapi.json` 自动生成 | `desktop-contracts` 等显式契约包（TS 类型） | **利好**：TS 契约比 OpenAPI JSON 更适合转 ArkTS 接口层，可写 TS→ArkTS 转换脚本 |
| UI | Web 独立前端 | `apps/ui` 一套 UI 服务 Web + Desktop + Admin | 内嵌 Web 的混合方案继续成立（同一套 UI） |
| 桌面模式 | 无 | Electron + 本地 sidecar + SQLite | **该模式不可移植到鸿蒙**（无 Node 运行时）；鸿蒙端只能做远程客户端，连 Web Host |
| API 稳定性 | 活跃但 1.x 相对收敛 | **重构进行中，未合入 main，高频 churn** | 鸿蒙端开发必须**冻结在 2.0 的某个提交**上，且预留契约测试防漂移 |
| 手机端 | 未规划 | **roadmap 明确「开发中」** | 建议先和朋友确认他们手机端的技术选型（Web 壳 / 原生 / 混合 / 鸿蒙优先还是先 iOS/安卓），避免重复建设 |

### 8.4 行动建议（2026-11-30 已确认信息修订）

朋友已确认：**① 桌面端 = Electron（已产出）；② 手机端方向未定，倾向考虑 Nuxt.js 打包；③ 2.0 预计下个星期合入 main。**

据此修订后的结论与节奏：

1. **等合入，别抢跑**。2.0 下周合 main 后，API 契约基线落在 main 上，鸿蒙端在合入后的提交上冻结契约即可，§8.3 里的"重构期对接最差时点"风险自然解除。
2. **对 Nuxt 路线的评估（关键）**：Nuxt 是 Web 框架，"打包"到手机只有两条真路径——
   - **PWA / 移动 Web**：Nuxt 输出移动站点，鸿蒙端用 ArkUI `Web` 组件加载（混合壳）。优点：和 `apps/ui` 同为 Vue 生态、组件可复用、一套代码全平台；缺点：壳内仍是网页，推送/后台/系统返回等原生能力要靠桥接。
   - **跨端框架出原生**：若想要真原生壳，Vue 技术栈对应 **uni-app x**（已支持 HarmonyOS NEXT），或 React Native for OpenHarmony（RNOH）/ Flutter OHOS。但 Nuxt 本身**不能**编译为鸿蒙原生应用——"Nuxt 打包"在鸿蒙语境下只能是 Web 壳形态。
3. **推荐组合（分两步走）**：
   - **第一步（鸿蒙端）**：Nuxt 移动站上线后，ArkUI 壳 + Web 组件加载（含登录态注入、系统返回、离线提示），2-3 人日出可用版本。这与朋友"Nuxt 打包"思路完全兼容——鸿蒙端就是那个"壳"。
   - **第二步（可选增强）**：聊天/会话页用原生 ArkTS 重写（对接 Web Host 的 SSE，`requestInStream` 模式成熟），其余页面维持 Web。推送通知接 Push Kit 时也需要原生层。
4. **需要朋友配合的一件小事**：Nuxt 移动站与 Web Host 的鉴权用一次性握手码（原生壳获取后注入 Web），比 cookie/localStorage 注入干净，建议在 2.0 合入时一并提。

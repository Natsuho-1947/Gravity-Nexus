# GNX 会话交接 / Session Handoff

> 更新时间：2026-12-02 · 收工记录：D-021 ⑤ JSONL 导出（PR #3）+ 项目完成状态 done（Issue #4，并入 PR #3），真机逐项验证通过。
> Last updated: 2026-12-02. D-021 step-5 JSONL export (PR #3) + project done state (Issue #4, folded into PR #3), all verified on device.

## 1. 当前状态 / Current State

- **Phase 0 ✅** 环境验证完成：MateBook Fold S（SPN-W52，API 26，OpenHarmony），devecocli 1.3.13-23.1，真机构建/部署/签名全通。
- **Phase 1 ✅** 最小垂直切片完成：双语 API 契约 + 零依赖 Node 后端原型 + ArkTS 客户端网络层，端到端验证通过（hilog `A00011/com.gravity.nexus/GNX: workspace status fetched: ...`）。
- **UI 外壳 ✅** Mac 风格界面完成：可收合毛玻璃侧边栏（金色 Logo 头像，黑底→透明/白标→金的像素级转换）+ 玻璃卡片（backdropBlur 8，玻璃面很透：浅 14%/深 18%）+ 方正卡片（首页 2×2 瓦片、空页居中 300px 方卡）+ 系统矢量图标。背景 = 纯垂直线性渐变（angle 180）+ 两个金色光斑（已修四边截断问题：blur 必须包大容器；已定位到卡片背后）。右下角暗斑问题已解释并修复（160 斜角致深色沉积右下角）。
- **Phase 2 第一切片 ✅（2026-11-28）Agent Hub + 聊天**：后端 v0.2.0-phase2（会话/消息/SSE 流式/忙锁 409/20s 超时/事件排队补发 + Provider 接口 + Mock 流式 Provider + OpenClaw 占位注册）；客户端 `net/AgentClient.ets`（POST/GET + requestInStream SSE 解析，TextDecoder 用 `new Uint8Array(chunk)`）+ `AgentPage.ets` 聊天 UI（气泡、流式光标 ▍、任务状态、错误提示、AppStorage 记 sessionId、aboutToDisappear 关流）。API_CONTRACT.md 已更新 v0.2。后端 curl 回归通过，应用部署验证通过（09:48:29.570Z）。
- **导航重构 ✅（2026-11-28 晚）分组侧边栏 + 10 页**：Index.ets 分组导航（分组小标题「工作站」「资源」，收起时隐藏标题；导航区包 Scroll 防溢出）。Tab 布局：首页(0) / 工作站：Agent(1)·日历(2)·笔记(3)·定时任务(4) / 资源：大模型(5)·OpenClaw(6)·技能(7)·终端(8)·文件库(9)。新增 `components/FeaturePlaceholder.ets` 共享占位组件（icon/title/desc 参数）+ 六个占位页（Notes/ScheduledTasks/Models/OpenClaw/Skills/Terminal，各 300px 方卡）；FilesPage 标题改「文件库」；**TasksPage.ets 已删除**（并入定时任务）。图标已核对：`square_and_pencil/timer/bolt(_fill)/gearshape(_fill)/wand_and_stars/doc_plaintext`。
- **日历月视图 ✅（2026-11-28 晚，已按用户反馈二次修正）**：CalendarPage——月网格（周一为首列，一~日表头）、上/下月切换（chevron 圆按钮）、今日金色高亮、`计划视图` Toggle。**计划条直接叠加在日历网格上**（路线图/甘特式，用户明确：不要下方独立百分比条，要能直观看到行程从几号开始到几号结束、具体做什么）：每个计划按起止日横跨对应日期列，跨周时按周分段延续，首段显示名称（白色小字，溢出省略），项目=金色 `gnx_accent`、日程=绿色 `gnx_success`。实现：WeekRow 类（days/startDay/endDay）+ 列定位 colOfDay()（leadingBlanks 换算）+ 段偏移/宽度百分比（每列 1/7，与日期格 layoutWeight(1) 对齐）。示例数据 planBars() 相对展示月生成，后接真实数据源。
- 应用包名 `com.gravity.nexus`；签名配置已重新生成。
- **项目/任务卡迭代 ✅（2026-11-28 深夜）**：任务卡紧凑化（36px 单行：色条+名称+日期，点击展开全部设置：Mac 色板 8 色、名称/日期/备注可编辑、隐藏开关）；隐藏任务收进任务栏底部「已隐藏」区（eye 图标恢复）；色板选中环 bug 已修（选中态必须用 Stack 叠加不能 Column）。ForEach key 含 color/cc/hidden/expandedId 但**不含 name/desc**（避免 TextInput 光标跳动）。
- **抄送已发送名单机制 ✅（2026-11-29 凌晨）**：`cc: string[]`（待发送勾选）+ `ccSent: string[]`（已发送锁定）；收纳卡片即发送（collapseCard：新勾选并入 ccSent、清空 cc、fire-and-forget 同步 /agent/tasks）；已发送联系人在下拉中锁定（色点+勾+「已发送」标签，点击无效），可继续追加新联系人再发送；紧凑卡/大卡带 paperplane 已抄送标记。旧数据迁移：cc 单字符串→数组、ccSent boolean true→当时 cc 名单。
- **项目页大卡同款操作 ✅**：ProjectsPage 卡片点开展开全设置（色板/名称/内容/日期/抄送多选/隐藏/删除，尺寸比任务栏大一圈）；整卡点击展开，chevron 收纳；因事件冒泡拆成 collapsedCard/expandedCard 两个 @Builder 分支。
- **搜索栏最终形态 ✅（用户已确认）**：pill 28vp 高，placeholder 10fp（渲染约 20px，`.placeholderFont`），点进去输入文字 14fp（渲染约 28px，`.fontSize`），放大镜图标 10fp 垂直居中（像素测量对齐：文字 412/图标 413/胶囊 413.5）；上下留空 12vp。
- 今日（2026-11-29 凌晨）commit：`4c7fe68`（抄送多选+项目大卡）、`6147b82`（ccSent 名单机制）、`ad3ec23`/`3f3c6e2`（搜索栏迭代+任务栏靠顶）、`34d6d7d`（placeholderFont 根因修复）、`86646d7`/`ee95576`/`cc76377`（字号定稿 20/28px）、`564ebeb`（handoff 补记）、`87cf1d0`（团队联系人列表靠顶，收工前最后一笔）。
- **团队 + 搜索 + Agent 任务同步 ✅（2026-11-28 深夜）**：
  - `model/Contact.ets`（Contact {id,name,title} + ContactStore，AppStorage `gnx_contacts`，种子：王总/李工/小陈）。
  - Project 模型扩展 `cc`（抄送联系人 id 数组）+ `hidden`；load() 内 falsy 检查做旧数据迁移（避免 ts2367）。PRESET_COLORS = 8 色 Mac 风格色板。
  - `pages/TeamPage.ets`：左联系人面板 264px（person_badge_plus 添加表单、首字母头像行）+ 右同页聊天卡（气泡、paperplane 发送、内存 chatCache Map）。搜索点联系人 → AppStorage `gnx_pending_contact` → 切 TeamPage 自动开聊天。**聊天卡不用 GlassCard**（自定义组件不能链式 width/height），玻璃样式内联。
  - `pages/GroupsPage.ets`：占位（person_3，群组功能规划中）。
  - Index.ets：新增「团队」分组（联系人(6)/群组(7)），资源区顺移（大模型8/OpenClaw9/技能10/终端11/文件库12，共 13 tab）；侧边栏搜索栏（magnifyingglass，展开态 TextInput+结果面板 max 6 条带类型徽章，收起态图标按钮点开；搜项目→tab 3，搜联系人→`gnx_pending_contact`+tab 6）。
  - 日历任务栏：cc 抄送下拉（联系人勾选，提示「勾选后项目将同步给 TA 的 GNX」）。
  - 后端 v0.2.1-phase2：`POST/GET /agent/tasks`（内存 agentTasks + syncedAt，token 同 8765）。curl 已回归通过。**API_CONTRACT.md 尚未补 /agent/tasks 文档（下次同步一并补）**。
  - ProjectStore.save() 自动同步：AgentClient.syncTasks()（POST /agent/tasks，fire-and-forget 静默失败）。
- **日历月份条重构 ✅（2026-11-29 白天，用户逐项确认）**：CalendarPage Swiper → 连续 List 月份条（25 个月在同一列表物理排列、每月只渲染一次，滑动全程无隐藏无重复；`List({ space, initialIndex, scroller })` 构造参数 + ListScroller——**本 SDK 无 .space/.initialIndex 属性**，只有构造参数）。停稳吸附居中（onScrollStop → snapToNearest 测 `monthCell-N` 矩形 → `scrollToIndex(i, true, ScrollAlign.CENTER)`，<4vp 视为已居中防循环）；onScrollIndex 实时更新头部年月；返回今日/箭头走 scrollToListIndex；开场 stripReady 透明度门控（首次 onAreaChange 居中后才显示）。月份间细线 Divider + 间距（全屏 48 / 紧凑 16，细线两侧各半）；全屏自适应一揽子（行高 50、字号 17、今日圆 38、周间隔 8、星期标题 15、头部导航按钮 34vp 组间距 10、星期标题 15）。
- **删除二次确认 ✅（2026-11-29）**：ProjectsPage 与 CalendarPage 任务栏 removeProject 前均弹 `showAlertDialog` 确认（标题含项目名，主键取消/删除，accent 红字）。
- **首页改版 ✅（2026-11-29，用户确认顺序）**：HomePage 今日行程/待办升级为大卡列表（每次切入从 ProjectStore 重读保证同步；条目行 = 色点+名称+日期/状态，最多 4 条超出提示；跳转：行程卡 → `gnx_pending_day` + 日历页自动开当日详情，待办卡 → 项目页；`onOpenTab` 回调由 Index 注入）。卡片优先级：行程 → 待办 → 审批 → 后端状态（后两者并排底部）。
- **Agent 会话列表 UI ✅（2026-11-29）**：AgentClient.fetchSessions() 对接 `GET /agent/sessions`；AgentPage 头部新增 plus 新建会话 / list_bullet 会话面板开关；面板列出全部会话（时间倒序、消息数、任务状态、当前高亮），切换 = 关旧 SSE → 拉历史 → 重开流。
- **D-020 数据边界决策 ✅（2026-11-29，见第 5 节）**：GNX↔OpenClaw 只同步结构化数据，聊天绝对隔离（背景：用户 OpenClaw 已接 QQ）。
- **D-021 第①步 ✅（2026-11-29 晚，数据模型改造，用户确认方案后实施）**：
  - **持久化地基（重大缺口修复）**：全工程原本无任何 PersistentStorage——`gnx_projects` 重启即丢、靠 ensureSeeded 重播种假数据。现 EntryAbility.onCreate 里先 `ProjectStore.initPersistence()` + `SyncStore.init()`（四个键落盘：gnx_projects / gnx_outbox / gnx_activity / gnx_device_id），重启数据保留。
  - **新文件 `model/Sync.ets`**：OutboxEntry（opId 幂等键/entityId/opType/baseRev/newRev/payload/actor/createdAt）+ ActivityEvent（id/ts/deviceId/actor/action/entityType/entityId/entityName/changedFields/revision，500 条环形上限）+ SyncStore（PersistentStorage 落盘、deviceId 首启生成 UUID util.generateRandomUUID）。
  - **Project 模型 +4 字段**：revision（版本号，冲突判定唯一依据，禁止时间戳判胜）、origin（创建者，区别于最后修改者）、lastModifiedBy、updatedAt（仅展示）。旧记录 load() 迁移补 revision=1。
  - **ProjectStore 三个统一写路径**：createOne/updateOne/deleteOne（actor 参数）——updateOne 自动 diff 九字段生成 changedFields，无变化不写不升版本；每次变更入 Outbox + 追加审计事件 + drainOutbox()（整包 POST /agent/tasks，成功出队、失败留队，draining 防并发重入；第②步再改逐条版本感知）。种子数据走 save() 原始路径不入审计（origin='system'）。
  - **调用点迁移**：ProjectsPage（addProject→createOne、mutateProject→updateOne、removeProject→deleteOne）+ CalendarPage（同款 mutateProject/removeProject，删除 refreshProjects 中间层）。所有现有操作 actor='user'；agent 来源待第②步 agent→client 同步时接入。
  - 静态检查/构建/部署全通过（2026-11-29 晚）。
- **长文本自适应修复 ✅（2026-12-01，用户逐项确认"很完美"）**：用户反馈"文字过多应该往下扩大文字区"（背景：计划卡片 desc 很长被截断），三文件 12 处统一改法——**固定行高 + maxLines 截断 → `constraintSize({minHeight})` + 加大 maxLines / `TextInput`→`TextArea` 随内容生长**。① HomePage：今日行程行/待办任务行 name `maxLines(1)→(2)`、行 `height(46)→constraintSize({minHeight:46})`；② ProjectsPage：紧凑卡/展开卡 name `maxLines(2)`、紧凑卡 desc `maxLines(2)→(4)`、展开卡 desc `TextInput→TextArea`（minHeight 38/maxHeight 160 超长内部滚动）；③ CalendarPage 任务栏：紧凑条目 name `maxLines(2)`+行 `height(36)→minHeight 36`、已隐藏条目 name `maxLines(2)`+行 `height(30)→minHeight 30`、展开态备注 `TextInput→TextArea`（minHeight 32/maxHeight 120）。用户逐屏确认：项目页 OK → 日历任务栏 OK → 收工。check_ets 干净、构建部署通过。（commit `ed6f689`）
- **计划卡丢失事故 + ReliableStore ✅（2026-12-01 上午，已部署验证）**：用户报"计划卡片设备重启后丢失"。诊断：服务端镜像完好（registryRev 38 含 gnx-dev-plan rev 1），仅本地丢——根因 = **PersistentStorage 惰性 flush，进程硬杀（设备重启/force-stop）丢全部未 flush 写入**（计划卡 00:5x 导入从未落盘）。修复：新建 `model/ReliableStore.ets`——全部 7 键（gnx_projects/gnx_outbox/gnx_activity/gnx_device_id/gnx_conflicts/gnx_contacts/gnx_last_registry_rev）集中 `filesDir/gnx_store.json` 单 JSON 文件，**每次写入 tmp→fsyncSync→原子 rename（写穿透）**，进程被杀/断电最多丢最后一次写且文件永不撕裂；init 时文件存在则权威覆盖 AppStorage，缺失/损坏则 captureAll 从 AppStorage 迁移（legacy persistProp 保留读取路径作一次性迁移源）；IO 失败 hilog 告警不崩。接线：Project.ets 9 处、Sync.ets 9 处（含 deviceId 生成、setLastSeenRegistryRev setNumber）、Contact.ets save（**gnx_contacts 首次持久化**——之前完全没存，重启丢联系人）、EntryAbility.onCreate 启动序 `initPersistence → SyncStore.init → ReliableStore.init(this.context)`。计划卡经 downSync 恢复（App 从 lastSeen -1 拉全量导入 4 项目）。**验证双通过（2026-12-01）**：① force-stop + 重启 → gnx_store.json md5 一致、4 项目含计划卡全部渲染；② `devecocli run` 重新部署同构建 → md5 一致——**部署不清 el2 数据**（修正 ④ 收尾 (a) 的旧结论，当时数据丢失实为 install 杀进程时未 flush 写入丢失，非目录清空；persistent_storage.lock mtime 跨部署不变为证）。注意 ContactStore 不加 persistProp（默认值 '' 会破坏 ensureSeeded 的 `=== undefined` 判断——已踩过并回退）。check_ets 干净、构建部署通过。
- **多智能体协作工作流启用（2026-12-01，PR #1 已合并）**：GPT 建立 `ai-collaboration/` 规范（AGENTS.md 双语、角色 GPT/GLM/Gemini、文件管理、主分支保护、每周审查、模板、每日收尾）。已读全部 15 文件（含 472fadd 最新 5 提交：GLM GitHub 最小权限、Gemini 未启用对齐）。**新政生效**：① 绝不直推 main，非简单改动走 `feature/fix/docs` 命名分支 + 聚焦 PR；② GLM PAT 权限 = Contents RW + PR RW + Issues RW + Metadata R（已扩展，可建 Issue/PR；令牌绝不与 GPT 共享）；③ 每开发日收尾：推分支 + DAILY_WRAPUP_REPORT + GitHub 请求 GPT 审查列具体问题；④ 同根因两次失败即停发 BUG_REPORT；⑤ PR 就是待并入区，文件在权威路径，不建 pending 副本目录；⑥ 用户是最终合并权，GPT 审查 ≠ 批准，沉默 ≠ 批准。工具：`github_sync.js` 支持 `GNX_BRANCH` 环境变量推分支（分支需先建，API POST /git/refs）。
- **D-021 ⑤ JSONL 导出 ✅（2026-12-01 下午，分支 `feature/d021-jsonl-export`，Issue #2，真机 E2E 验证通过）**：操作历史页（ActivityPage）右上导出图标（`doc_text_badge_arrow_up`）→ 导出面板（脱敏开关默认开 Toggle + 说明 + 取消/导出）→ `DocumentViewPicker.save()`（`newFileNames: ['gnx-activity-YYYYMMDD-HHmm.jsonl']`，filemanager 系统对话框选位置）→ `fs.openSync(uri, READ_WRITE|CREATE|TRUNC)` 写入。数据层 `SyncStore.exportJsonl(opts: ActivityExportOptions)`：镜像页面四组筛选（actor/action/time/query）过滤 `gnx_activity`，脱敏开启时 deviceId 截 8 位前缀（activity() 每次全新解析副本，原地截断不污染存储），时间正序（旧→新），首行 `ExportMetaLine`（type:'meta'、format:'gnx.activity.export/1'、exportedAt、count、redacted、filters），之后每行一个 ActivityEvent；事件只含元数据（无内容/聊天，守 D-020）；空筛选不发开选择器。**真机验证**：3 事件导出 → 下载目录文件生成 → 4 行全部 JSON 可解析 → 完整 deviceId（2af4a9ad-a7d2-…）不在文件任何位置、仅 8 位前缀 → meta 各字段正确。注意：事件 `id` 为每条随机 UUID（非设备标识，保留供消费方去重，与 deviceId 脱敏无关）。`@Builder exportPanel` 直接读 @State（坑 ⑥）；picker 保存对话框自动化：文件夹 GridItem 点击=选中（按钮变"打开"），需再点"打开"进入目录后按钮回"保存"。
- **项目完成状态（done）✅（2026-12-02 晚，Issue #4，并入 PR #3 同分支，真机逐项验证通过）**：背景——已完成/到期项目会永远留在项目栏/任务栏/日历，模型里原本没有"完成"概念。实现：`Project`/`RemoteTaskRecord` + `done: boolean` + `doneAt: string`（FIELD_NAMES 追加 → 审计 changedFields 自动追踪；服务端 payload 镜像零改动；load()/fromRemote/applyRemote 容错补默认值）。**项目栏 ProjectsPage**：卡片左上复选框（自定义 Stack+Circle+checkmark，玻璃风）→ 勾选进入复选模式，右上"+"换批量栏（已选 N/全选/取消全选/完成/删除），清空勾选自动退出；展开详情内"完成"按钮（checkmark_circle，绿色 gnx_success）；底部"(已完成 N 项)"折叠分组（仅项目栏可见）+ 单项"恢复" + "清空已完成"（走 deleteOne，同步+审计一致）；主列表只显未完成。**日历 CalendarPage**：任务栏条目同款复选框+批量栏（全选/取消/完成/删除，小尺寸 pill）；已完成不再显示于任务栏（visibleProjects）、路线图条（monthProjects）、当日详情（dayProjects）——按用户决定日历不保留已完成历史轨迹；展开详情内也有"完成"。**首页 HomePage**：新"超时项目"卡（endDate<今天且未完成，exclamationmark_triangle + gnx_error，超时 N 天=今日-截止日，空则整卡隐藏，点击跳项目页）；今日行程/待办排除已完成。**存储增长结论（用户问"是否需要定时压缩"）：不需要**——活动日志已 500 条环形上限、Outbox 投递即清、gnx_store.json 每次全量重写，唯一增长源=项目数组，由"清空已完成"约束。**真机验证**（MateBook Fold S）：首页超时卡（GNX 客户端开发·超时 2 天）→ 项目页勾选复选框出批量栏 → 批量完成移入(已完成)分组 → 存储 done=true+doneAt+rev 7→8+审计 changedFields=["done","doneAt"]+Outbox upsert rev8（离线留队）→ 恢复回主列表 → 详情内完成 → 首页超时卡消失 → 任务栏不显已完成+复选框批量栏 → 恢复复原（rev 11）。坑：dump 布局时 DevEco Code 终端/小艺等窗口文字混入，**"恢复"等按钮必须限 x<1800 且核对在 GNX 窗口内再点**，绝不能点终端窗口元素。
- **GPT 复审处理 ✅（2026-12-02 深夜，PR #3，分支 feature/d021-jsonl-export，6 项修复全过真机验证）**：
  - **① 导出预览**：ActivityPage 导出面板内预览块——`exportOpts()` 预览与导出共用构造（同数据/同筛选/同脱敏/同序列化，仅 exportedAt 不同），`previewLines()` 取 exportJsonl 前 4 行展示（Scroll 高 96、monospace 9fp）。真机验证：面板显示"前 3 行 / 共 3 行"+meta 行原文。**问题 3 根治**：筛选谓词提取为 `SyncStore.matchActivityFilter()` 唯一实现，ActivityPage.filtered() 与 exportJsonl 共用（页面/导出/预览三处一套逻辑，防漂移），ActivityPage 私有 sameDay 移除，重构后真机回归 22/22 渲染正常。
  - **② 脱敏完善**：`ActivityExportOptions.redact`（原 redactDeviceId 改名）；redact 开启时 deviceId→8 位前缀 + entityName→`[redacted]` + meta.query 非空→`[redacted]`；保留 entityId/事件 id/ts/actor/action/changedFields/revision（关联元数据，枚举类非内容）；`ExportMetaLine.redaction` 新字段（策略描述串 'deviceId:8char-prefix,entityName:placeholder,query:placeholder' 或 'none'）。真机验证：① 筛选此实体按钮设 query='p-seed-3'（搜索框 `devecocli ui text` 因 IME 弹出布局漂移输入不进，改走详情页"筛选此实体的关联事件"按钮设 query）→ 预览 meta `"query":"[redacted]"` ✓；② E2E 导出文件 `/storage/Users/currentUser/Download/gnx-activity-20261202-2220.jsonl`：3 行全部可解析、entityName 均为 [redacted]、deviceId 仅 8 位前缀、完整 deviceId/项目名不在文件任何位置、meta 含 redaction 字段与 actionFilter=overdue ✓。
  - **③ 超时系统事件**：`ProjectStore.checkOverdue()`——done/endDate 空/未到期跳过；去重键 `"entityId|endDate"` 持久化于 `gnx_overdue_marks`（ReliableStore.STRING_KEYS 追加，上限 500，改期=新周期同周期跨重启只发一次）；事件 actor='system'/action='overdue'/changedFields=['endDate']，不入 Outbox（派生状态）；EntryAbility onCreate+onForeground 接线；ActivityPage 筛选 chips + 超时（actionColor #FF9500）、fieldLabel done→'完成'/doneAt→'完成时间'。真机验证：启动补记（p-seed-1 事件 c2540c8c…）✓ 跨 3+ 次启动去重 ✓ 超时筛选 2/16 只显超时事件 ✓ **改期→新周期**（存储级操控 endDate 11-30→11-25：新 mark 键+新 overdue 事件，marks 3 条）✓ **复原→不再记**（改回 11-30 重启：overdue 事件仍 3 条无新增）✓。
  - **④ done 旧客户端兼容（双层）**：客户端 `applyRemote` 仅 `typeof r.done === 'boolean'` 时采纳（缺失保留本地，显式 false 亦采纳）；服务端 server.js upsert 载荷同缺 done+doneAt 时从 stored 复制完成态。**Node 对真 server 验证**：旧端建（无 done）→新端 done=true→旧端编辑无字段→保留 done=true+doneAt ✓ 显式 done=false 权威 ✓。**真机全周期验证（compat-t2）**：curl 旧式建 rev1（无 done/doneAt）→ 应用导入 done=false ✓ → UI 完成 → rev2 done=true 落 server ✓ → 停服编辑 tasks.json 删 done/doneAt、rev→3、registryRev+1（旧服务端模拟）→ 重启应用 downSync → **本地 done=true+doneAt 保留、revision=3 采纳、0 冲突** ✓ → UI 删除清理（server rev5 墓碑、outbox 清空）✓。
  - **⑤ 首页前台刷新**：EntryAbility.onForeground `checkOverdue()` + `AppStorage.setOrCreate<number>('gnx_foreground_tick', Date.now())`；HomePage `@StorageLink('gnx_foreground_tick') @Watch('onForegroundTick')` → loadProjects()。验证：静态检查 + 构建 + 冷启动真机回归（Home 数据渲染正确）；前台 tick 无 hilog 埋点无法稳定自动化断言，如实归类。
  - **额外修复 A（downSync import bug，测试暴露的真 bug）**：downSync import 路径原不查待投递操作——离线删除的实体会被下行同步"复活"（真机复现：p-seed-2/p-seed-3 被重新导入）；修复为 `pendingEntities.indexOf(r.id) >= 0` 跳过导入。污染状态经 curl 合法 re-delete 清理（顺带真机验证了删除冲突 UI 两次"采用远端"路径）。
  - **额外修复 B（JSCrash 崩溃循环，④ 测试暴露）**：测试载荷缺 startDate/color → `fromRemote`/`applyRemote` 把 undefined 带进本地状态 → HomePage 待办卡/ProjectsPage 紧凑卡 `formatShort(undefined)` → `undefined.split` → **TypeError → JSCrash（exit 254, reason=Js Error）→ 冷启动崩溃循环**（首页也崩因待办卡同款调用）。修复四层：`load()` 补 name/color/startDate/endDate 兜底（恢复已落盘坏记录，崩溃循环解除）；`fromRemote` 核心字符串字段 `remoteStr()` 兜底默认值；`applyRemote` 缺失字符串字段保留本地值（与 done"缺失=无表态"同语义）；`formatShort` parts<3 原样返回不抛错。真机验证：坏记录仍在盘时新构建启动正常（Home" ~ 12.20"渲染、项目页" – 12.20"渲染、无崩溃）✓；契约 task-sync.md §2 补"畸形/部分记录容错"双语条款 ✓。
  - **测试分类汇总**：check_ets_files 全过（仅 EntryAbility 预存模板参数 warning）；devecocli build 两次成功；服务端 Node curl 兼容回归通过；真机 UI 验证（①②③④ 改期/复原、删除冲突解决、导出 E2E、JSCrash 恢复）全过；⑤ 静态+冷启动回归。
  - **设备/服务端状态（收尾时）**：本地 p-seed-1@r11 + gnx-dev-plan@r2、outbox/conflicts 空、marks 3 条、activity 20 条（含 3 条 overdue 事件）；server registryRev=57（compat-t1/t2 墓碑、p-seed-2/3 墓碑）；导出样例文件在 Download。
- **GPT 二轮复审处理 ✅（2026-12-03 凌晨，PR #3 同分支 a9e9a2e 之上，2 项修复+1 项记录全过真机验证）**：
  - **① downSync 后漏记超时事件（GPT 验收核心）**：原启动序 onCreate.checkOverdue → downSync 异步导入，服务器导入的已超期项目巡检看不到（首页日期推导显示超时但无 ActivityEvent）。修复=全路径接线巡检：`downSync` changed 块内补跑（导入/采纳远端后立即巡检，**无需二次重启**）；`createOne`/`updateOne` 尾部接线（**运行期新建/改期/完成态切换当场生效**）；`resolveTakeRemote` 接线（采纳远端新截止日）。id|endDate 去重与 done 跳过语义不变。**真机验证**：(a) 验收用例——curl 服务端导入已超期项目 `p-gpt-ov`（endDate 2026-11-21）→ **一次冷启动** downSync 导入即出 `agent:create` + `system:overdue` 双事件（activity 23→25），UI 操作历史渲染"超时了 · GPT 复审验收-已超期项目 12-02 23:56 · 系统" ✓；(b) 运行期改期——应用运行中 UI 日期选择器改 gnx-dev-plan 截止日 12.31→11.27，`system:overdue` 事件**当场入账**（activity 27→29，mark `gnx-dev-plan|2026-11-27` 同步落盘，未重启）✓；(c) done-skip 隔离——存储级删除已完成项目 p-seed-1 的 mark（done=true、endDate 过去、mark 缺失）→ 冷启动巡检跳过：无新事件、mark 未回写 ✓；(d) 未来日期恢复 11.27→12.31 无新事件 ✓。
  - **② 旧版 /agent/tasks POST 全量接口完成态保护**：原 handler `tasks.map(normalizeTask)` 直接整表替换，不保留旧记录 done/doneAt。查证：鸿蒙客户端代码库对 `POST /agent/tasks` 调用为零（上行只走 /ops、下行只走 GET，AgentClient grep 实证）；但 macOS 端 teammate 维护不在此仓库、无法排除 v0.2 旧客户端 → 采取防御：同 id 记录载荷同缺 done+doneAt 时从替换前记录保留完成态（与 /ops 同规则）。**Node curl 对真 server 验证**：旧式全量同步（p-seed-1 载荷剥离 done/doneAt）→ server 保留 done=true + doneAt=2026-12-02 ✓（验证后 tasks.json 从备份恢复、registryRev 复原）。**已知限制记录在案**：全量替换强制 `deleted: false`（v0.2 无墓碑），旧客户端对含墓碑的 v0.3 登记表全量同步会把墓碑复活——契约明文禁止，见下条。
  - **③ 契约文档（双语）**：task-sync.md §6 重写——完成态保护规则 + **兼容边界**（鸿蒙客户端零调用实证、仅过渡期保留、macOS 脱离后移除、墓碑复活限制与禁令）；§7 客户端算法补第 4 条（下行导入/采纳后立即补跑超时巡检，运行期修改同触发）；API_CONTRACT.md `POST /agent/tasks` 节同步补废弃说明+完成态保护+墓碑限制。
  - **④ marks 500 上限逐出风险（GPT 低优先级观察，记录不阻塞）**：`SyncStore.addOverdueMark` 超上限逐出最早标记，仍处超期状态的旧项目理论上可能再产生一次 overdue 事件。代码注释已记录；**留存策略待办**：⑥ 留存与并发测试时按实体清理已删项目标记或提升上限。
  - **测试分类**：check_ets_files 全过（Project/Sync）；devecocli build 成功 + 部署；服务端 node --check + curl 兼容验证；真机 UI 验证 ①(a)(b)(d) UI 驱动 + ①(c) 存储级操控（分类如实：c 为测试环境操控模拟"mark 意外丢失"场景）。
  - **坑记录**：(a) `pgrep -f "server.js"` 会匹配到自身命令行（kill 误伤会话），杀进程用 `ps -ef | grep 'nod[e] backend/server.js'` 括号防自匹配；(b) `pickProjectDate` endDate 钳制（新 endDate < startDate 时 startDate 跟随，ProjectsPage.ets:193）——改期测试会顺带动 startDate，验收断言要看双字段；(c) force-stop 后 GNX 窗口 id 变（529→531），每次重启必须 `devecocli ui window list` 重查；(d) 应用内 DatePicker（showDatePickerDialog）无独立窗口，在 nexus0 内 dump；滚轮列 swipe 一次约移 4-5 格、点击槽位一次移 1-2 格。
  - **设备/服务端状态（收尾时）**：本地 p-seed-1@r12(done) + gnx-dev-plan@r7（12.01–12.31 已复原）、outbox/conflicts 空、marks 5 条、activity 32 条（含 4 条 overdue 事件：p-seed-1×2、p-gpt-ov×1、gnx-dev-plan×1）；测试实体 p-gpt-ov 已 UI 删除（server 墓碑 rev2）；server registryRev=65。

## 2. 待验证 / Awaiting User Verification

- 团队 + 搜索 + Agent 任务同步版本 ✅ 已部署（2026-11-29 00:59，workspace status fetched: 2026-11-28T16:59:56.772Z）。用户可过一遍：侧边栏搜索（搜项目/联系人、收起态搜索图标）、团队页（添加联系人、点开聊天、发消息）、群组占位页、日历任务栏抄送下拉、任务卡展开/隐藏/恢复。
- 抄送名单机制 + 项目大卡 + 搜索栏字号 ✅ 已部署并逐项经用户确认（2026-11-29 凌晨，最新部署验证 17:40:06Z）。
- 已推送 commit：`061d770`（首同步）、`6655891`、`55eaa60`（项目功能）、`6d779a3`（紧凑任务卡）、`0c60a13`（任务卡全设置）、`021ea53`（团队+搜索+agent tasks 切片，10 文件）、`4c7fe68`…`cc76377`（2026-11-29 凌晨系列，见第 1 节）。
- 后端曾于 2026-11-28 深夜崩溃一次（ERR_HTTP_HEADERS_SENT，日志被重启覆盖无法定位）；已加 `process.on('uncaughtException')` 崩溃日志保活（server.js 顶部），再崩可从 server.log 定位。若复现，重点查 send() 双写路径。

## 3. 路径 / Paths

| 内容 | 路径 |
|---|---|
| HarmonyOS 项目根 | `/storage/Users/currentUser/Documents/DevEcoStudioProjects/GNX/` |
| 后端原型 | `<项目根>/backend/`（server.js / API_CONTRACT.md / start.sh / server.log） |
| GitHub 私有仓库 | `Natsuho-1947/Gravity-Nexus`（"Personal AI Workspace"，路线图/决策/设计文档源） |
| 仓库文档本地快照 | `/data/storage/el2/base/temp/deveco/gravity-nexus-repo/`（README、AGENTS.md、docs/*、knowledge/*） |
| 系统图标全量名单 | `/data/storage/el2/base/temp/deveco/symbol.json`（4164 个，来源 openharmony global_system_resources）；速查表 `/data/storage/el2/base/temp/deveco/sysicons.md` |
| Logo 源文件 | `/data/storage/el2/base/temp/deveco/gnx_logo_black.png`（V1.0.1 黑底版）；已复制为 `entry/src/main/resources/base/media/logo.png` |
| ClashBox 续签 | `/storage/Users/currentUser/Documents/DevEcoStudioProjects/clashbox_install/续签重装.sh`（证书约 2027-11-28 到期） |

**注意**：GitHub PAT 不落盘（安全规则），新会话需要访问仓库时向用户索取。

## 4. 架构摘要 / Architecture

### 后端原型（临时，设备本地 Node v24.18.1）
- `backend/server.js` v0.2.2-phase2：端口 **8765**；`GET /health` 免鉴权；其余需 `Authorization: Bearer gnx-dev-token`。Phase 2 Agent 接口：`POST/GET /agent/sessions`、`GET/POST /agent/sessions/{id}/messages`（202/409 忙锁）、`GET /agent/sessions/{id}/events`（SSE 流，单会话单流）、`POST/GET /agent/tasks`（任务同步，**v0.2.2 起落盘镜像 `backend/data/tasks.json`**：原子写 tmp+rename、启动恢复、`data/` 目录不入 git（sync 脚本 SKIP_DIRS）；**客户端为权威（D-019），登记表仅镜像**）。Agent Hub 拥有会话/SSE 分发/忙跟踪/20s 超时；Provider 只 emit 事件（MockProvider 启用，OpenClawProvider 占位）。事件断流排队、重连补发。落盘已回归验证（POST→重启→GET 原样恢复，2026-11-29）。
- 启动：`sh backend/start.sh`（nohup，日志 backend/server.log）。**设备重启后必须重新执行**。
- **重启/杀进程必须在本地 shell 做**（本工具 bash 就在设备上，是 20020186 用户）：`ps -ef | grep server.js | grep -v grep | awk '{print $2}' | xargs -r kill`；`hdc shell` 是受限 shell（kill 无权限、无 bash）。
- **已修 bug（勿重蹈）**：`handleAgentRoutes` 内部 `return send(...)` 返回 undefined，外层 if 判 falsy 落到 404 二次写头 → `ERR_HTTP_HEADERS_SENT` 崩溃。已改为 `AGENT_ROUTE_RE.test()` 判路由。
- baseUrl 是配置值，后续迁移 Mac mini（决策 O-008 仍开放）。

### 客户端（ArkTS）
- `pages/Index.ets`：侧边栏外壳。展开 208px / 收起 64px，250ms 动画；头部显示 Logo 图片（展开 28px 圆角 7 + 文字，收起 30px 圆角 8）；底部收合按钮 chevron_left/right；内容区 Scroll 内 Column `alignItems(HorizontalAlign.Center)` 用于居中页面。背景 = 线性渐变 + 两个金色模糊光斑；**光斑必须包在大容器里再 blur**（blur 输出会裁剪在组件包围盒内，直接 blur 圆形会出四条截断边）。
- `pages/HomePage.ets`：**2×2 方正卡片**（constraintSize maxWidth 560；每卡内高 148；状态卡可点击重试；今日日程/待办任务/待审批占位卡）。
- `pages/CalendarPage.ets`：月视图（周一首列网格 + 上下月切换 + 今日金圈高亮）。**卡片宽度自适应窗口**（已去掉 560 上限，width 100% + 24px 边距，跟随窗口缩放；其余页面仍 560 居中，如需全自适应再说）。**计划视图开关在页首「日历」标题右侧**（Mac 风：小号 Toggle 34×19 + 12px 标签 + 11px「示例数据」提示，无底板）。计划条**叠加在日历上**（路线图式）：细条 12px 高（文字 8px）、起止日横跨日期列、跨周分段延续、首段显示名称；项目金/日程绿。PlanBar 类：name/startDay/endDay/kind；WeekRow 类：days/startDay/endDay。
- `pages/{Notes,ScheduledTasks,Models,OpenClaw,Skills,Terminal}Page.ets`：占位页，全部用 `components/FeaturePlaceholder.ets`（参数 icon/title/desc，300px 方卡）。
- `components/{GlassCard,FeaturePlaceholder}.ets`：GlassCard = 毛玻璃卡（backdropBlur 8 + 0.5px 边框 + 阴影，padding 16，radius 16，玻璃面很透：浅色 `#24FFFFFF` 约14%/深色 `#2E202022` 约18%）。用法：`GlassCard() { ... }` 尾随闭包；**不能在自定义组件实例上链式 onClick**，要放在内部内容根节点上。FeaturePlaceholder = 共享占位组件。用户后续要求：设置页可调毛玻璃强度（未做，待办）。
- `net/WorkspaceClient.ets`：`http://127.0.0.1:8765`，fetchStatus() 返回 Promise。
- 主题：`resources/base/element/color.json` + `dark/element/color.json`，`gnx_*` 前缀令牌（text_primary/secondary/tertiary、accent、glass_surface、glass_border、separator、shadow、success、error、gradient/blob 色）。浅色=白+金 `#B8860B`，深色=黑金 `#1C1C1E`+`#D4AF37`，跟随系统深浅色。
- 图标全部用系统 SymbolGlyph（已逐一核对 symbol.json，勿凭空猜名字）：侧边栏 `house/message/calendar/folder/list_checkmark`（激活 `_fill`+金色），卡片 `clock/list_checkmark/seal/calendar/folder/message`。

## 5. 已定决策 / Decisions

- **用户设计输入（2026-11-28 晚，重要）**：自用场景以 Mac 上的 OpenClaw 为主控 Agent（coordinator）；**架构必须保持 Provider 可插拔**，方便后续其他大模型或类 OpenClaw 软件接入；**用户要能"一键接入"自己的 OpenClaw——即使 OpenClaw 跑在另一台设备上**（GNX 定位是移动设备客户端：笔记本、平板）。整体思路需慎重设计。对应架构要点：
  1. Hub 仍在 Mac mini（与 OpenClaw 同机），移动设备是瘦客户端（符合 SYSTEM_ARCHITECTURE）；
  2. Provider 配置模型：`{type: openclaw|dsh|codex|…, endpoint, credentials, enabled}`，OpenClaw 适配器只认网关地址，不假设同机；
  3. 一键接入流程（待设计）：设置 → 添加 Provider → 填网关地址+密钥 → 连接测试/能力发现（capability manifest）→ 启用；
  4. 用户可指定某个已注册 Provider 为主控 coordinator（默认 OpenClaw）；
  5. 客户端 workspace 地址也是配置项（现在的 baseUrl 硬编码要改）。
  此设计输入待用户确认后写入仓库 SYSTEM_ARCHITECTURE/DECISIONS（仓库同步时处理）。
  **组件划分（用户已确认，2026-11-28）**：两个 GNX 组件 + 一个第三方——① GNX 客户端（移动设备瘦客户端，即当前鸿蒙 App，将来 Mac/Windows 客户端）；② GNX 服务端 Hub（Mac mini，承载 Agent Hub/审批/会话/任务/日历/文件 + Provider 适配器）；③ OpenClaw 第三方不改（不 fork、独立升级），只写适配器对接。工程结构已对应：`backend/` = 服务端，`entry/` = 客户端，最终仓库同样一分为二。离线场景明确放弃（用户确认，类比远程控制）。
- **D-020 GNX↔OpenClaw 数据边界（2026-11-29 用户确定）**：只同步结构化讯息（项目/任务/日程，走 `/agent/tasks` 类接口双向同步）；**聊天内容绝对隔离**——GNX 会话与 QQ 等其他 OpenClaw 通道的会话各自独立上下文，互不可见。OpenClaw 适配器必须为 GNX 开隔离会话（独立 session/记忆命名空间），结构化数据是唯一交叠点。背景：用户 OpenClaw 已接 QQ，GNX 定位为富客户端第二通道。
- **D-021 离线优先 + 冲突解决 + 操作审计（2026-11-29 用户与 GPT 讨论后确定，远端推送 `66362cc`/`410fba5`）**：离线可继续本地编辑并排队重连；本地/远端冲突必须可查看，提供保留本地/采用远端/手动合并/稍后处理；独立操作历史时间线（区分 origin 与 last_modified_by）；日志可筛选导出 JSONL 供 AI 分析（默认脱敏、不导出聊天——守 D-020、用户主动发起）。完整规格：仓库 `docs/SYNC_AND_AUDIT_SPEC.md`（本地无此文件，远端独有）。**实施顺序**：①事件 Schema/实体版本/操作 ID/持久化 Outbox → ②版本感知同步+冲突检测 → ③冲突 UI → ④操作历史 UI → ⑤JSONL 导出 → ⑥留存与并发测试。现状差距：ProjectStore 无版本号/无同步状态/无审计事件，操作历史页不存在；第①步为数据模型改造切入。
- 包名 `com.gravity.nexus`（用户选定）。
- UI 风格：Mac 风、双侧边栏导航、毛玻璃卡片；浅色纯白+金、深色黑金；两套主题跟随系统（用户选定）。
- 图标：功能性图标一律用 HarmonyOS 系统 Symbol 矢量库（主题自适应、零资产）；**GPT 图像生成只用于品牌/插画类资产**。用户曾提议接 GPT API 生成 SVG 图标（更美感的定制图标），暂缓，留作后续可选项。
- 卡片布局：方正偏正方形（2×2 瓦片 + 方形空状态卡），内容列 maxWidth 560 居中。
- 后端原型跑在 Fold S 本地（脚手架性质），生产目标 Mac mini。
- 仓库 AGENTS.md 规则有效：用户是 workspace 所有者、agent 是协作者；最小垂直切片先行。
- **仓库同步工作流（2026-11-28 用户确定）**：每次修改后都同步 GitHub（方便其他 Agent 协同开发）；**单仓 monorepo**：`Natsuho-1947/Gravity-Nexus` = 现有 docs/knowledge/AGENTS.md/README.md + `entry/`（客户端）+ `backend/`（Hub）+ `tools/`（工具脚本）+ `SESSION_HANDOFF.md` + 根配置（build-profile.json5 等）。同步用 `tools/github_sync.js`（免 git 二进制，走 GitHub git data API，本地算 blob sha 只传变更，不做删除只告警；token 只从 env `GNX_GITHUB_TOKEN` 读，**绝不硬编码/提交**）。用法：`GNX_GITHUB_TOKEN=<write PAT> node tools/github_sync.js "commit msg"`。**待用户提供 write 权限 PAT（Fine-grained，Contents: RW，仅 Gravity-Nexus）后执行首次同步**；当前只读 PAT 无法推送。

## 6. 导航重构 ✅ 已完成 / Sidebar Restructure (Done, 2026-11-28 晚)

分组侧边栏已落地（详见第 1 节）。设计要点（保留备查）：

- **首页**（保留，总览仪表盘：后端状态/今日日程/审批速览）
- **工作站**：Agent、日历（月视图+路线图+右侧任务栏）、**项目（新，2026-11-28）**、笔记、任务
- **项目功能 ✅（2026-11-28 晚）**：`model/Project.ets` 共享数据模型（AppStorage key `gnx_projects`，JSON；Project 类 id/name/desc/color/startDate/endDate/byAgent；ProjectStore.ensureSeeded/load/save，parseDate/formatDate/formatShort 工具）。「项目」页（ProjectsPage）：项目卡列表（色条+名称+Agent 分配徽章+内容+日期段+删除）+ 右上角 + 展开新建表单（名称/内容 TextInput、6 色预设色板、开始/结束日期 `getUIContext().showDatePickerDialog`、取消/添加）；数据存 AppStorage。日历页：路线图条改读项目数据（跨月钳制 barStartDay/barEndDay，条色 = 项目自定义色，白字项目名）；**右侧可收纳游戏风任务栏**（questExpanded 状态，展开 264px/收起 52px，毛玻璃背景 backdropBlur 30，任务条目 = 色条+名称+Agent 徽章+内容+日期段，250ms 动画）；日历内容 maxWidth 720 居中。**下一步**：项目数据落 Hub 后端持久化 + 默认由 Agent 分配（ROADMAP Phase 3 已记）。
- **资源**：大模型（Provider 管理）、OpenClaw 控制、技能、终端、文件库（原「文件」）

三个已确认设计点：
1. 原「任务」页并入「定时任务」——只留一个入口，Agent 工作流任务状态在 Agent 聊天界面里查看；
2. **终端直接做可交互**（远程执行命令）——需要：命令白名单/审计日志、危险命令确认、输出流式回传（复用 SSE）、客户端终端 UI（命令输入 + 滚动输出）。属新增范围（原 ROADMAP 没有，仓库同步时补记）；
3. **首页保留**作总览仪表盘。

后续对接：大模型/OpenClaw 页对接 Provider 配置模型；日历甘特条接真实数据源（现为示例数据）。

## 7. 待办（按优先级）/ Next Steps

1. ~~导航重构~~ ✅ 已完成（2026-11-28 晚，见第 1/6 节）。
1a. ~~API_CONTRACT 补 /agent/tasks 文档~~ ✅ 已完成（2026-11-29，commit `1774b51`；后随落盘升级为 v0.2.2 节：镜像语义/字段清单/64KB 上限）。
1c. ~~任务登记表落盘（B 方案）~~ ✅ 已完成（2026-11-29）：`backend/data/tasks.json` 原子写 + 启动恢复 + 回归验证；**架构澄清记为 D-019**（GNX 客户端=主体与权威，后端=卫星：Agent 宿主+可插拔存储节点；A 方案「Hub 权威」被否决）；ROADMAP Phase 3 表述已改为「Agent 分配走 agent→客户端，客户端权威入库」。
1b. ~~后端崩溃排查~~ ✅ 已闭环（**2026-11-29 深夜真根因**：ERR_HTTP_HEADERS_SENT——`send()`/`sendError()` 不 return 返回 undefined，已处理请求被主路由误判未处理落到 404 兜底二次 writeHead；修复=两者 `return res`，此前"AGENT_ROUTE_RE 判路由"只是修了另一种 404，见第 3a 节）。修后 server.log 零复现，uncaughtException 日志器在位兜底。
2. **Phase 2 剩余**：审批记录与委派确认（AGENT_ECOSYSTEM.md 审批生命周期；D-020 边界下审批/委派也只走结构化通道）、Provider 错误分类细化；~~会话列表 UI~~ ✅ 已完成（2026-11-29，见第 1 节）。后端迁移 Mac mini 后写真实 OpenClaw 适配器（**必须按 D-020：GNX 隔离会话/独立记忆命名空间，仅结构化数据交叠**）。迁移方式已确认：SSH 远程登录控制 Mac mini（用户已知悉），从 Fold S 终端 `ssh user@ip` 部署 `backend/`，`node server.js` 常驻，客户端 baseUrl 改为局域网 IP。
3. 日历：~~甘特条接真实任务数据~~ ✅、~~月视图点日期查看当日日程~~ ✅（当日详情浮层 + 首页行程跳转交接）。
3a. **D-021 落地（2026-11-29 起）**：~~第①步数据模型改造（持久化地基 + revision/opId + Outbox + 审计事件 + mutate 统一写路径 + 调用点迁移）~~ ✅ 已完成（见第 1 节）。**第②步按契约实施中（契约先行，2026-11-29 晚用户确认「合并做」）**：
  - **契约已完成 ✅**：`packages/api-contracts/` 四份文档（README 索引+通用约定+兼容性规则 / workspace-api v1 / agent-hub v1 / **task-sync v0.3 版本感知同步**）。核心设计：任务记录带 revision/origin/lastModifiedBy/updatedAt/deleted 墓碑；登记表级 registryRev 单调计数 + processedOpIds 幂等窗口（500 条）；`POST /agent/tasks/ops` 批量操作（applied/conflict/duplicate/invalid 逐条结果，baseRev 判定绝不用时间戳）；`GET /agent/tasks` 含墓碑与 registryRev；下行合并规则（agent 记录客户端权威入库 D-19、用户编辑优先于未批准 Agent 提案）；三态 synced/pending/conflicted；旧 `POST /agent/tasks` 标废弃过渡保留。本地快照目录 = `/data/storage/el2/base/temp/deveco/gravity-nexus-repo/packages/api-contracts/`（pull_docs.sh 已扩展 packages 范围）。
  - **后端 v0.3 ✅（2026-11-29 深夜）**：server.js（约 620 行）实现 `POST /agent/tasks/ops`（handleTaskOps：invalid/duplicate 幂等判定 → delete+版本匹配→墓碑 → upsert+baseRev 匹配→normalizeTask 入表 → 版本不匹配→conflict 带 currentRev/currentRecord）、GET /agent/tasks 含 registryRev+墓碑、registryRev/processedOpIds 随 tasks.json 落盘（结构 {tasks, syncedAt, registryRev, processedOpIds}）、旧 POST /agent/tasks 全量替换标废弃过渡保留、API_VERSION='0.3.0-phase2'。重启持久化验证通过（"restored from disk: 3 item(s), registryRev=9"）。ops 语义回归 5/5（create applied/duplicate/conflict 带 currentRev/update applied/delete applied）+ 路由回归 8/8（200/405/404/401/health）全过、零异常。
  - **后端偶发崩溃根治 ✅（2026-11-29 深夜）**：**ERR_HTTP_HEADERS_SENT 根因**（即 11-28 深夜同款崩溃）：`send()` 原来不 return（返回 undefined）→ `return send(res,200,...)` 的调用方（如 handleTaskRoutes GET /agent/tasks）拿到 falsy → 主路由误判"未处理"落到 404 兜底 → 同一 res 二次 writeHead 抛异常；`sendError()` 同病。客户端其实已收到正确响应（所以功能一直"正常"），但每次命中都写崩溃日志。修复：send/sendError 均 `return res`。修后日志零复现。
  - **客户端② ✅（2026-11-29 深夜，已部署真机）**：AgentClient 加 `submitOps()`（POST /agent/tasks/ops）与 `fetchRegistry()`（GET /agent/tasks），新增 RemoteTaskRecord/TaskRegistryPayload/OpSubmitResult/OpsResponse 接口；删除废弃的 syncTasks()。ProjectStore.drainOutbox() 改造：OutboxEntry 加 conflicted 标记，pendingOutbox() 过滤未冲突条目 → 按 v0.3 组装 {deviceId, ops:[{opId,entityId,opType,baseRev,newRev,actor,payload}]} 提交 → applied/duplicate/invalid 出队（invalid 丢弃防毒丸）、conflict 走 markConflicted() 隔离留待③、成功后记 lastSeenRegistryRev。新增 downSync()：registryRev 变化才拉取合并——未知非墓碑记录导入（记 'create' 审计，actor=远端 origin）、远端 revision 更高且本地无 pending 操作采纳远端（'update' 审计带字段 diff）、墓碑与有 pending 的实体跳过（墓碑留待③用户裁决）。SyncStore 加 pendingOutbox/markConflicted/lastSeenRegistryRev（PersistentStorage 键 gnx_last_registry_rev）。Index.aboutToAppear 挂 downSync()+drainOutbox()（离线积压补投递）。save() 去废弃整包推送，上行统一走 drainOutbox。check_ets_files 干净、构建部署通过。
  - **客户端③：冲突 UI ✅（2026-11-29 深夜，已部署真机）**：数据层——SyncStore 新增 ConflictItem（entityId/kind='edit'|'delete'/localJson/remoteJson）与 `gnx_conflicts` 持久化列表（addOrReplaceConflict 同实体去重）；drainOutbox 冲突时捕获双方快照（本地=op payload、远端=服务端 currentRecord）；downSync 遇远端墓碑+本地记录在+无在途操作 → 生成 delete 冲突（有自己的删除在途不算冲突）。解决动作（ProjectStore）——`resolveKeepLocal`（保留本地=基于远端 revision rebase 后重放：记录在→upsert、已删→重放删除 enqueueDeleteOp）、`resolveTakeRemote`（采用远端=墓碑→本地同步删除；有记录→applyRemote 覆盖或导入；均不再发操作）；`updateOne/deleteOne` 冲突感知：编辑/删除未决冲突实体时自动 rebase 到远端版本并清除旧冲突（用户主动编辑即表态保留本地，"手动合并"由此实现——展开卡片直接编辑）。UI（ProjectsPage）——`@StorageLink('gnx_conflicts')` 联动；冲突横幅（有未决冲突常驻，onClick 挂内部 Row——自定义组件不能链式 onClick）；冲突卡：本地/远端两侧对比（名称/内容/日期，墓碑与缺失容错展示）+ 四选一按钮（保留本地/采用远端/手动合并=展开编辑/稍后处理）；项目卡紧凑态与展开态均加红色"冲突"角标（#FF3B30），ForEach key 加冲突态。审计：解决动作记 'sync'/'delete'/'create' 事件（④时间线可见）。图标先验 symbol.json（exclamationmark_triangle 在）。check_ets 干净、构建部署通过。**真机 E2E 冲突全链路验证 ✅（2026-11-29 深夜，模拟双端并发）**：杀后端→App 离线开 p-seed-1 隐藏开关（Outbox 入队）→起后端→curl 以 deviceId 'mac-sim' 同任务改名（baseRev 竞争）→App 内开关 p-seed-2 触发批量投递→p-seed-1 op 服务端判 conflict（批次 1/2 applied）→冲突横幅"1 条同步冲突待处理"+卡片红"冲突"角标出现→点"处理"展开本地/远端对比面板→点"保留本地"→rebase 重放提交 applied（registryRev 13，服务端 rev 4 本地版本胜出、hidden=true 生效）→横幅与角标自动清除。收尾还原：双侧开关关闭、mac-sim curl 改回原名（rev 6）、重启 App downSync 采纳，双侧状态一致干净。**测试教训**：(a) `hdc shell aa force-stop` 会丢近期未 flush 的 PersistentStorage 写入（第一轮因此失败，离线编辑在 force-stop 后消失）——有未投递 Outbox/近期本地编辑时禁 force-stop；(b) 真机 UI 驱动用 `hdc shell uitest dumpLayout`+`uiInput click`（每次点击前重 dump 取新坐标，窗口位置会漂移）；(c) verify_ui 工具当前故障（内部 structured outputs 配置错误），不可用。
  - **客户端④：操作历史时间线页 ✅（2026-11-30 上午，已部署真机验证）**：新建 `entry/src/main/ets/pages/ActivityPage.ets`——`@StorageLink('gnx_activity')` 联动实时刷新（drain/downSync 异步写入自动刷新列表）；搜索框（名称/实体 ID）+ 操作者（全部/用户/Agent/系统）/操作（创建/更新/删除/同步）/时间（今天/近 7 天）三组筛选 chips 可叠加；时间线行 = 动作色点（创建 #34C759/删除 #FF3B30/同步 #007AFF/其他品牌金）+ 标题（动作+实体名）+ rev 徽章 + 变更字段 chips + 时间·操作者·设备（deviceId 前 8 位）；点击行展开详情（事件 ID/实体 ID/设备 ID + "筛选此实体的关联事件"按钮→按 entityId 搜索）；空状态区分"无匹配"与"暂无记录"。Index.ets 接入：工作站区导航"操作历史"（tab 13，clock_arrow_2_circlepath 图标，追加在任务之后避免重排现有 tab 号）。真机验证：开关操作实时联动（事件即时出现）、筛选叠加（用户+同步=0/1 无匹配）、详情展开、恢复全部，均通过。**布局坑修复（用户反馈"条目隔太远"）**：初版左轨连线用 `Column().width(2).layoutWeight(1)` 想画时间线竖线——**页面在 Scroll 的无界高度约束内，layoutWeight(1) 把每行撑满整个剩余视口（单行实测 992px），后续行全部推出屏外、一屏只见一条**；改为去掉连线保留色点 + 收紧行 padding（top 6/bottom 5），多行同屏紧凑显示已验证。**意外的真实冲突 E2E 验证 ✅（2026-11-30 上午，非人工构造）**：夜间后端 nohup 进程死亡 + 上午部署清了 App 数据（deviceId/activity 丢失、重新种子化 rev 1）→ 11:00 本地开隐藏开关（op 入队、drain 失败静默积压）→ 11:05 手动重启后端 → 后续一次开关操作触发 drain：积压 op 对上服务端高 rev（6）判 conflict 并记录 → 用户再次编辑该实体时 `updateOne` 冲突感知自动 rebase 到远端版本（rev 6→7）并清除冲突 → 重放批次 1/1 applied（registryRev 17）→ 双侧最终一致（rev 7、hidden=false）。**D-019 冲突感知编辑链路在真实条件下端到端走通**（区别于 11-29 人工构造的 E2E：本次冲突从"积压投递"自然产生、由"继续编辑"自然解决，全程无人工干预冲突面板）。
     - **④收尾新教训（2026-11-30）**：(a) ~~`devecocli run` 部署清数据~~ **已修正（2026-12-01 实证）**：部署不清 el2 目录（persistent_storage.lock mtime 跨部署不变），当时丢数据实为 **PersistentStorage 惰性 flush + install 杀进程**——与 force-stop 同根因，且当天 deviceId/activity 丢失是 11-29/30 全程无写穿透的累积表现，**已由 ReliableStore 根治（2026-12-01）**；(b) 后端 `nohup node server.js &` 夜间死亡（无崩溃日志、疑似 SIGHUP），且重启命令 `> server.log` 会截断旧日志——收工前考虑 setsid/tmux 守护，重启日志用 `>>`；(c) `drainOutbox` 的 `.catch(() => { draining=false })` 静默吞错——离线积压时无日志无告警（ops 不丢、可重试，但排查全靠猜），⑤/⑥ 时补一条 hilog；(d) 排查"服务端 rev 跳变之谜"的方法论：服务端 applied 用 op 的 newRev（normalizeTask(payload, newRev)），rev 7 = 客户端 rebase 后的 newRev——**rev 数字本身就是线索，先反推 op 再查代码路径，别急着怀疑数据被清**。
   - **下一步（⑤起）**：~~⑤JSONL 导出（默认脱敏、不导出聊天，守 D-020）~~ ✅ 已完成（2026-12-01，分支 `feature/d021-jsonl-export` / Issue #2，待 PR 审查合并）。→ api-contracts TS 契约包 + 契约测试（Gugu 借鉴 ③，独立 Issue/PR）→ ⑥留存与并发测试（drainOutbox catch 补 hilog 仍待做）。
  - **咕咕（Gugu-web）借鉴清单已归档（2026-11-30 用户确认）**：评估报告与"要学的/不学的"清单在 `knowledge/GUGU_HARMONYOS_ANALYSIS.md` + `knowledge/GUGU_TAKEAWAYS.md`（原分析文档在工程根目录，已移入 knowledge/ 进同步范围）。要点：学协议不学架构——①SSE 事件协议（任务独立于连接、断线快照+续流、ID 关联、资源流与对话流分离，Phase 3 接 OpenClaw 用）；②`interaction_required` 危险操作确认+一次性 token（Phase 3 审批）；③契约代码化（TS 契约包+冻结提交+契约测试，⑤ 顺手把 api-contracts 落地）；④Agent API Key 用 `@ohos.security.asset` 安全存储（明文 preferences 禁止）；⑤Agent 工具轨迹/耗时/token 消耗进审计时间线（`actor='agent'` 已预留，GNX 版 LoopScope）；⑥一次性握手码（未来设备授权）。不学：重后端（Agent Loop/RAG/沙盒）、Electron sidecar 本地后端、混合 Web 壳（GNX 保持全原生薄注册表）。**明天开工（2026-12-01）：D-021 ⑤ JSONL 导出**。**开发计划已放进 App**（2026-11-30 深夜，用户要求）：项目卡片"GNX 开发计划"（entityId `gnx-dev-plan`，12.01–12.31，含 ⑤⑥/Phase2/Phase3/待办四段计划）经服务端 ops 创建（registryRev 18）+ App downSync 导入——后续会话在项目页/审计里看到它属正常数据，勿删。注意首页 HomePage 是 aboutToAppear 一次性加载，downSync 晚于首页渲染时首页不回填（潜在小优化：HomePage 接 @StorageLink）。
4. 仓库同步：**首次同步已完成（2026-11-28，commit `061d770`）**；**Monorepo 二次重构（2026-11-29 晚，GPT 执行 `9b0f60b`/`c9d53f2`/`3b9334f`）**：鸿蒙客户端 `harmonyos7/` → `apps/harmonyos7/`、Mac 端 `mac/` → `apps/macos/`（纯移动，43 文件逐字节校验一致），新增 `packages/`（api-contracts/data-models/sync-protocol/agent-protocol/test-fixtures，仅 README 占位）、`tests/`（integration/contract/e2e/scenarios 规划）、`infrastructure/`、`docs/MONOREPO_STRUCTURE.md`（目录职责权威文档）。`backend/`、`tools/`、`docs/`、`knowledge/` 留根共享。GPT 在 `3b9334f` 已把 `tools/github_sync.js` 的映射改为 `apps/harmonyos7/` 前缀，本地已采纳远端版（勿用本地旧版覆盖）。本地 DevEco 工程路径不变，仅远端仓库路径变。**每次修改后跑**：`sh tools/sync_github.sh "commit msg"`（write PAT 存于仓库外 `~/.gnx_github_token`，OpenHarmony 文件系统不支持 chmod，实际权限 rw-rw----（组=系统 file_manager，单用户设备风险可控）；**token 绝不进仓库/文档/命令行参数，收工前已扫描工程+快照 0 处明文**）。**推送前先拉取**：`sh tools/pull_docs.sh [--force]`——GPT/用户/teammate 会直接在 GitHub 改文件，本地若不跟进会覆盖远端新改动（2026-11-29 发生过 `16f8e90` 冲掉 D-021，已恢复）。默认只下载远端独有文件、不同的只告警不覆盖（退出码 1），确认后加 `--force`。`apps/macos/`、`apps/harmonyos7/README.md`、`packages/`、`tests/`、`infrastructure/` 为远端独有，告警属正常，不拉不推不删。
5. 可选：GPT API 生成品牌化 SVG 图标（用户提供 API）。
6. 可选：设置页支持调节卡片毛玻璃强度（blur + 透明度），用户已提出需求。
7. ClashBox 证书续签（2027-11）。
8. **正式 Logo V1.2.1 集成 ✅（2026-11-30 上午）**：用户上传官方 Logo 到远端 `assets/brand/logo/`（README 注明：浅色用 #B8860B 透明底、深色用 #D4AF37，V1.2.1 为发布规格 89% 画布宽）。Illustrator 导出 SVG 内含 `<style>` CSS 类（ArkUI 不支持），新工具 `tools/inline_svg_style.js`（v2）转换：类内联为属性 + display:none 隐藏子树完整删除（栈式配对，v1 只删开标签致黑底 rect 泄漏）+ 清空组。转换后特性全在 ArkUI 支持范围（polyline/polygon/line/transform/stroke-miterlimit，无滤镜渐变文本）。已集成 `entry/src/main/resources/base/media/logo.svg`（浅色）+ `dark/media/logo.svg`（深色），删除原 logo.png 双份。构建部署通过；**浅色模式像素级验证通过**（snapshot_display 截图 + jpeg-js 解码采样：侧栏 logo 区 13.8% #B8860B 金色像素、76.1% 浅背景、零暗块）；深色版同管线转换、结构校验通过，视觉验证待设备切深色模式时确认。**本环境工具链备忘**：`snapshot_display` 仅支持 .jpeg 后缀；`power-shell wakeup` + `power-shell timeout -o 600`（防自动锁屏）；设备锁屏后 uitest/hdc 均无法解锁需人工；jpeg-js 装于 `/data/storage/el2/base/temp/deveco/imgtool/`；本会话模型不支持读图，视觉验证走"截图→Node 解码→区域像素统计"路径。**sync_github.js 不处理删除**：本地删文件后远端残留（本次 logo.png 与新 logo.svg 并存会导致资源名冲突），已用 GitHub Contents API DELETE 手动清理（两个坑：DELETE 请求必须带 `Content-Length` 头，否则 Node 走 chunked 编码 GitHub 报 422 "message/sha weren't supplied"；批量 API 调用间加延时防限流）。后续若再删文件需手动 API 删或给 sync 工具加删除清单机制。

## 8. 常用命令 / Commands

```bash
# 静态检查（改完 .ets 先跑这个）
# → MCP 工具 check_ets_files

# 构建 + 真机部署
devecocli build
devecocli run --skip-build

# 看状态获取日志（-x 是 dump 模式会退出；不带 -x 会一直流式导致超时）
hdc shell hilog -x | grep "A00011/com.gravity.nexus/GNX"

# 后端重启（设备重启后）
bash backend/start.sh
curl -s http://127.0.0.1:8765/health
```

## 9. 已知坑 / Known Quirks

- `devecocli run` 偶发报 "developer mode" 提示失败，重试即可。
- raw.githubusercontent 有时超时：改用 GitHub API + base64 解码。
- 增量构建异常时删 `.hvigor` 和 `build` 目录重来。
- 本机即目标设备（DevEco Code 跑在同一台 Fold S 上）：UI 自动化勿点自身窗口、勿杀自身进程；`verify_ui` 仅在用户显式要求时使用。
- **UI 像素测量工作流（2026-11-29 验证有效）**：应用窗口化运行、常被终端盖住/最小化 → `hdc shell aa force-stop com.gravity.nexus && hdc shell aa start -b com.gravity.nexus -a EntryAbility` 拉前台（aa start 对已在跑的 ability 不会恢复最小化窗口，必须先 force-stop）；`hdc shell uitest dumpLayout -p /data/local/tmp/layout.json` 拿组件精确 bounds（区分 hostWindowId）+ `hdc shell uitest screenCap -p xxx.png` 截图 + Node PNG 解码脚本量像素（模板：`/data/storage/el2/base/temp/deveco/searchbar_measure2.js`）。
- **ArkTS 布局坑（追加 2026-11-29）**：① `TextInput .fontSize()` **不作用于 placeholder**，要 `.placeholderFont({size})`，否则 placeholder 恒 ~14fp——搜索栏"字缩不小"的根因；② **Scroll 内容小于视口时默认垂直居中**，要靠顶需 `.align(Alignment.Top)`（任务栏已修）；③ 自定义组件实例不能链式 width/height（TeamPage 聊天卡改内联玻璃样式）；④ ArkUI 点击事件会冒泡到父容器，整卡 onClick + 内部按钮的组合要拆成收起/展开两个独立分支（ProjectsPage 已按此重构）；⑤ **`layoutWeight(1)` 子项在 Scroll 的无界高度约束内会把所在行撑满整个剩余视口**（ActivityPage 左轨连线实测单行 992px、后续行全被推出屏外，"每条占一屏"）——Scroll 内的 wrap 内容禁用 layoutWeight 拉伸，连线/填充改固定尺寸或去掉（2026-11-30 修复）；⑥ **@Builder 函数的参数按值传递，状态变化不触发 builder 内 UI 刷新**——ActivityPage 筛选 chip 曾把 `this.actorFilter` 作为 `current` 参数传入 chipRow，点击后筛选生效（列表读 @State 正常重渲）但 chip 金色高亮不动（用户反馈"按了没视觉效果"）；修复：builder 内直接读 @State（加 `isChipOn()` 判定方法，调用点去掉 current 实参），真机像素级验证通过（金色高亮 2182px 随选中 chip 移动、恢复正确）。同类问题排查线索：**builder 内直接引用 @State 的部分会刷新（如 expandedId 详情展开正常），只有经参数中转的状态会滞留**；⑦ **列表条目"固定行高 + maxLines"必然截断长文本**——行高用 `constraintSize({minHeight})` 而非 `height()`，文本加大 maxLines 让其折行向下扩展；单行编辑框（TextInput 固定高度）显示/编辑长内容受限，展示+编辑一体的字段改 `TextArea` + `constraintSize({minHeight, maxHeight})`（超 maxHeight 内部滚动），2026-12-01 三页 12 处统一按此修复（用户反馈"文字过多应往下扩大文字区"）；⑧ **PersistentStorage 惰性 flush 不可靠，禁作为唯一持久化（2026-12-01 计划卡丢失事故根因）**——`persistProp` 写入仅在系统内部时机 flush，进程硬杀（设备重启、force-stop、install 杀进程）丢全部未 flush 写入，flush 时机完全不可控；且 legacy 读取偶发失败（2026-12-01 08:16 部署后 boot：persistent_storage 11616B 完好在盘但 persistProp 读出空、deviceId 无故重生，原因未明）。**修复 = ReliableStore**（fsync 写穿透，见第 1 节）；legacy persistent_storage 仅保留作一次性迁移源。排查此类事故的取证顺序：先拉服务端 tasks.json（镜像完好度）→ 再拉本地 persistent_storage/gnx_store.json（XML 需先 unescape 再 JSON.parse 双层）→ 对照 deviceId/registryRev 反推 boot 次数与丢失点。

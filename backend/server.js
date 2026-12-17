/**
 * GNX Workspace API — Phase 2 prototype server (Agent Hub slice).
 * GNX Workspace API — Phase 2 原型服务端（Agent Hub 切片）。
 *
 * Minimal Node.js server with zero dependencies: implements the contract in
 * API_CONTRACT.md. Throwaway scaffolding; the real backend comes later.
 * 零依赖的最小 Node.js 服务端：实现 API_CONTRACT.md 中的契约。
 * 属一次性脚手架，正式后端后续另行实现。
 *
 * Agent Hub owns sessions, SSE delivery, busy tracking and timeouts.
 * Adapters only produce events; OpenClaw stays a registered stub until the
 * backend moves to Mac mini.
 * Agent Hub 负责会话、SSE 分发、忙跟踪与超时；适配器只产出事件。
 * 在后端迁移到 Mac mini 之前，OpenClaw 保持为已注册的占位实现。
 */
const http = require('http');
const https = require('https');
const fs = require('fs');
const path = require('path');
// Phase 4 Slice 1: pluggable Storage Node prototype (isolated from the task registry).
// Phase 4 Slice 1：可插拔 Storage Node 原型（与任务登记表隔离）。
const { FileStore } = require('./storage/store');
const { handleStorageRoutes } = require('./storage/routes');
const { ClipboardStore } = require('./clipboard/store');
const { handleClipboardRoutes, closeAllClipboardStreams } = require('./clipboard/routes');
const { NetworkConfigStore } = require('./lucky/config');
const { DdnsScheduler } = require('./lucky/ddns');
const { resolveActiveCertFiles, issueCertificateDns01, needsAutoRenew } = require('./lucky/acme');
const { handleNetworkRoutes } = require('./lucky/routes');

// PR #11 review fix: GNX_PORT / GNX_DATA_DIR allow the test suite to spawn an
// isolated instance on a private port + temp dir so real data is never touched.
// PR #11 审查修复：GNX_PORT / GNX_DATA_DIR 让测试可以拉起隔离实例（独立端口 +
// 临时目录），绝不触碰真实数据。
const PORT = Number(process.env.GNX_PORT) > 0 ? Number(process.env.GNX_PORT) : 8765;
const TOKEN = 'gnx-dev-token'; // Prototype placeholder, not a real credential. / 原型占位符，非真实凭证。
const API_VERSION = '0.3.0-phase2';
const PHASE = 'phase2-prototype';
const PROVIDER_TIMEOUT_MS = 20000;
const MAX_BODY_BYTES = 65536;
const OPID_WINDOW = 500; // Idempotency window: remember the last N processed opIds. / 幂等窗口：记住最近 N 条已处理 opId。

// ---------------- Agent task registry (client-canonical, backend mirror) ----------------
// v0.2.2: the GNX client stays the canonical owner of tasks/projects (DECISIONS D-019);
// this registry is a file-persisted mirror so the agent keeps its context across restarts.
// v0.2.2: GNX 客户端仍为任务/项目的权威所有者（DECISIONS D-019）；本登记表为落盘镜像，
// 让 Agent 在服务重启后仍保有上下文。后续换 PostgreSQL。
const DATA_DIR = process.env.GNX_DATA_DIR && process.env.GNX_DATA_DIR !== ''
  ? process.env.GNX_DATA_DIR
  : path.join(__dirname, 'data');
const CONFIG_FILE = process.env.GNX_CONFIG_FILE && process.env.GNX_CONFIG_FILE !== ''
  ? process.env.GNX_CONFIG_FILE : '';
const networkStore = new NetworkConfigStore({ dataDir: DATA_DIR, configFile: CONFIG_FILE });
const LISTEN_PORT = networkStore.effectiveLanPort();
const TASKS_FILE = path.join(DATA_DIR, 'tasks.json');

function loadTasksFromDisk() {
  try {
    const raw = fs.readFileSync(TASKS_FILE, 'utf8');
    const parsed = JSON.parse(raw);
    if (Array.isArray(parsed.tasks)) {
      agentTasks = parsed.tasks;
      agentTasksSyncedAt = typeof parsed.syncedAt === 'string' ? parsed.syncedAt : null;
      registryRev = typeof parsed.registryRev === 'number' && parsed.registryRev > 0 ? parsed.registryRev : agentTasks.length;
      processedOpIds = Array.isArray(parsed.processedOpIds) ? parsed.processedOpIds : [];
      console.log('[GNX] agent tasks restored from disk: ' + agentTasks.length + ' item(s), registryRev=' + registryRev + ', syncedAt=' + agentTasksSyncedAt);
    }
  } catch (e) {
    // First run or unreadable file: start empty. / 首次运行或文件不可读：从空清单开始。
  }
}

function persistTasksToDisk() {
  try {
    if (!fs.existsSync(DATA_DIR)) {
      fs.mkdirSync(DATA_DIR, { recursive: true });
    }
    const tmp = TASKS_FILE + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify({
      tasks: agentTasks,
      syncedAt: agentTasksSyncedAt,
      registryRev: registryRev,
      processedOpIds: processedOpIds,
    }));
    fs.renameSync(tmp, TASKS_FILE); // Atomic on same filesystem. / 同文件系统下原子替换。
  } catch (e) {
    console.error('[GNX] failed to persist agent tasks: ' + (e && e.message ? e.message : String(e)));
  }
}

// Keep the prototype alive on unexpected errors, but always leave a trace.
// 原型阶段遇到未捕获异常时保活，但必须留下排查线索。
process.on('uncaughtException', (err) => {
  console.error('[GNX] uncaught exception: ' + (err && err.stack ? err.stack : String(err)));
});

function send(res, code, body) {
  const payload = JSON.stringify(body);
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(payload);
  // Must return a truthy value: callers like handleTaskRoutes use the return
  // value to decide whether the request was handled. Returning undefined made
  // handled GETs fall through to the 404 catch-all and crash with
  // ERR_HTTP_HEADERS_SENT (the intermittent crash logged since Nov 28).
  // 必须返回真值：handleTaskRoutes 等用返回值判断请求是否已被处理。
  // 曾返回 undefined，导致已应答的 GET 落到 404 兜底二次 writeHead，
  // 抛 ERR_HTTP_HEADERS_SENT（即 11-28 以来记录的偶发崩溃根因）。
  return res;
}

function sendError(res, code, errCode, message) {
  // Must propagate send()'s truthy return so `return sendError(...)` callers
  // correctly report the request as handled (see send() note above).
  // 必须把 send() 的真值返回传出去，`return sendError(...)` 的调用方才能正确
  // 报告"请求已处理"（见上方 send() 注释）。
  return send(res, code, { error: { code: errCode, message: message } });
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = '';
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        reject(new Error('BODY_TOO_LARGE'));
        req.destroy();
        return;
      }
      data += chunk;
    });
    req.on('end', () => resolve(data));
    req.on('error', (e) => reject(e));
  });
}

function newId(prefix) {
  return prefix + '_' + Date.now().toString(36) + '_' + Math.random().toString(36).slice(2, 8);
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// ---------------- Agent Hub ----------------
// Provider interface:
//   id: string, capabilities: string[]
//   processMessage(session, content, emit): Promise<void>
//     emit(event) forwards one SSE event object to the session stream.
// Provider 接口：适配器只通过 emit 产出事件，不接触传输层。
const sessions = new Map(); // id -> session

function emit(session, event) {
  const payload = 'data: ' + JSON.stringify(event) + '\n\n';
  if (session.stream && !session.stream.destroyed) {
    session.stream.write(payload);
  } else {
    session.pending.push(payload);
  }
}

class MockProvider {
  constructor() {
    this.id = 'mock';
    this.capabilities = ['chat', 'streaming'];
  }

  async processMessage(session, content, emit) {
    emit({ type: 'task.update', taskState: 'running' });
    const reply =
      '收到："' + content + '"。\n' +
      '我是 Mock Provider，Agent Hub 的流式链路已打通。' +
      'OpenClaw 适配器将在后端迁移到 Mac mini 后接入，届时由真实 Agent 接管会话。';
    for (const ch of reply) {
      emit({ type: 'message.delta', text: ch });
      await sleep(25);
    }
    emit({ type: 'task.update', taskState: 'succeeded' });
  }
}

class OpenClawProvider {
  // Registered stub: the real adapter talks to the OpenClaw gateway on the
  // Mac mini and is wired in when the backend leaves this device.
  // 已注册的占位实现：真实适配器对接 Mac mini 上的 OpenClaw 网关，
  // 待后端迁移后接入。
  constructor() {
    this.id = 'openclaw';
    this.capabilities = ['chat', 'streaming', 'memory'];
    this.available = false;
  }

  async processMessage() {
    throw new Error('OpenClaw adapter is not configured on this host yet.');
  }
}

const providers = { mock: new MockProvider(), openclaw: new OpenClawProvider() };
const ACTIVE_PROVIDER = 'mock';

function runProvider(session, content, assistantMessageId) {
  const provider = providers[session.provider];
  let settled = false;
  let timer = null;

  const finish = (err) => {
    if (settled) {
      return;
    }
    settled = true;
    if (timer !== null) {
      clearTimeout(timer);
    }
    session.busy = false;
    const msg = session.messages.find((m) => m.id === assistantMessageId);
    if (err) {
      session.taskState = 'failed';
      if (msg && msg.status === 'streaming') {
        msg.status = 'failed';
      }
      emit(session, {
        type: 'error',
        code: err.message === 'PROVIDER_TIMEOUT' ? 'PROVIDER_TIMEOUT' : 'PROVIDER_ERROR',
        message: err.message === 'PROVIDER_TIMEOUT'
          ? 'Provider timed out after ' + PROVIDER_TIMEOUT_MS + 'ms; no duplicate side effects were produced.'
          : String(err.message || err),
      });
      emit(session, { type: 'task.update', taskState: 'failed' });
      emit(session, { type: 'message.failed', messageId: assistantMessageId });
    } else {
      if (msg && msg.status === 'streaming') {
        msg.status = 'complete';
        emit(session, { type: 'message.completed', messageId: assistantMessageId });
      }
    }
  };

  timer = setTimeout(() => {
    finish(new Error('PROVIDER_TIMEOUT'));
  }, PROVIDER_TIMEOUT_MS);

  const dispatch = (event) => {
    if (event.type === 'message.delta' && typeof event.text === 'string') {
      const msg = session.messages.find((m) => m.id === assistantMessageId);
      if (msg) {
        msg.content += event.text;
      }
    }
    emit(session, event);
  };

  Promise.resolve()
    .then(() => provider.processMessage(session, content, dispatch))
    .then(() => finish(null))
    .catch((e) => finish(e));
}

function sessionSummary(session) {
  return {
    sessionId: session.id,
    provider: session.provider,
    createdAt: session.createdAt,
    messageCount: session.messages.length,
    taskState: session.taskState,
  };
}

const AGENT_ROUTE_RE = /^\/agent\/sessions(?:\/([^/]+))?(?:\/(messages|events))?$/;

function handleAgentRoutes(req, res, url) {
  const match = url.pathname.match(AGENT_ROUTE_RE);
  if (!match) {
    return false;
  }
  const sessionId = match[1] || null;
  const action = match[2] || null;
  const session = sessionId !== null ? sessions.get(sessionId) : null;

  if (sessionId === null && action === null) {
    if (req.method === 'GET') {
      return send(res, 200, { sessions: Array.from(sessions.values()).map(sessionSummary) });
    }
    if (req.method === 'POST') {
      return readBody(req)
        .then((body) => {
          let title = '';
          try {
            const parsed = JSON.parse(body);
            if (parsed && typeof parsed.title === 'string') {
              title = parsed.title;
            }
          } catch (e) {
            // Empty or non-JSON body is acceptable for session creation.
          }
          const now = new Date().toISOString();
          const session = {
            id: newId('sess'),
            title: title,
            provider: ACTIVE_PROVIDER,
            createdAt: now,
            messages: [],
            pending: [],
            stream: null,
            busy: false,
            taskState: 'idle',
          };
          sessions.set(session.id, session);
          return send(res, 201, {
            sessionId: session.id,
            provider: session.provider,
            createdAt: session.createdAt,
          });
        })
        .catch(() => sendError(res, 413, 'BODY_TOO_LARGE', 'Request body exceeds 64KB.'));
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.');
  }

  if (session === null) {
    return sendError(res, 404, 'SESSION_NOT_FOUND', 'Unknown session: ' + sessionId);
  }

  if (action === null) {
    return sendError(res, 404, 'NOT_FOUND', 'Use /messages or /events sub-paths.');
  }

  if (action === 'messages') {
    if (req.method === 'GET') {
      return send(res, 200, { messages: session.messages });
    }
    if (req.method === 'POST') {
      return readBody(req)
        .then((body) => {
          let content = '';
          try {
            const parsed = JSON.parse(body);
            if (parsed && typeof parsed.content === 'string') {
              content = parsed.content;
            }
          } catch (e) {
            // fall through to validation below / 交由下方校验处理
          }
          if (content.trim() === '') {
            return sendError(res, 400, 'INVALID_MESSAGE', 'Field "content" must be a non-empty string.');
          }
          if (session.busy) {
            return sendError(res, 409, 'TASK_IN_PROGRESS', 'A message is still being processed; wait for it to finish before sending another.');
          }
          const now = new Date().toISOString();
          const userMessage = { id: newId('msg'), role: 'user', content: content, status: 'complete', createdAt: now };
          const assistantMessage = { id: newId('msg'), role: 'assistant', content: '', status: 'streaming', createdAt: now };
          session.messages.push(userMessage);
          session.messages.push(assistantMessage);
          session.busy = true;
          session.taskState = 'queued';
          send(res, 202, {
            userMessageId: userMessage.id,
            assistantMessageId: assistantMessage.id,
            taskState: session.taskState,
          });
          runProvider(session, content, assistantMessage.id);
        })
        .catch(() => sendError(res, 413, 'BODY_TOO_LARGE', 'Request body exceeds 64KB.'));
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.');
  }

  // action === 'events': Server-Sent Events stream. / SSE 事件流。
  if (req.method !== 'GET') {
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.');
  }
  if (session.stream && !session.stream.destroyed) {
    return sendError(res, 409, 'STREAM_ALREADY_OPEN', 'Another event stream is already open for this session.');
  }
  res.writeHead(200, {
    'Content-Type': 'text/event-stream',
    'Cache-Control': 'no-cache',
    'Connection': 'keep-alive',
  });
  res.write('retry: 2000\n\n');
  for (const payload of session.pending) {
    res.write(payload);
  }
  session.pending = [];
  session.stream = res;
  const keepAlive = setInterval(() => {
    try {
      res.write(': ping\n\n');
    } catch (e) {
      // writer closed / 连接已关闭
    }
  }, 15000);
  req.on('close', () => {
    clearInterval(keepAlive);
    if (session.stream === res) {
      session.stream = null;
    }
  });
  return true;
}

// ---------------- Agent task registry ----------------
// v0.3 (task-sync contract, packages/api-contracts/task-sync.md):
// revision-aware mirror with tombstones, a monotonic registryRev, and an
// opId idempotency window. The client stays canonical (D-019).
// v0.3（任务同步契约，packages/api-contracts/task-sync.md）：
// 版本感知镜像：墓碑、单调 registryRev、opId 幂等窗口。权威仍在客户端（D-019）。
let agentTasks = [];
let agentTasksSyncedAt = null;
let registryRev = 0;
let processedOpIds = [];

function findTask(entityId) {
  for (const t of agentTasks) {
    if (t.id === entityId) {
      return t;
    }
  }
  return null;
}

// Issue #7 (Schedule v8 §4.1): resolve the entity type of a stored/persisted
// record. Missing/empty → 'project' (all pre-schema records are projects);
// any other non-empty string is taken as-is (forward compatibility).
// 解析已落盘记录的实体类型：缺失/空串 → 'project'（Schema 2 之前的记录全是项目）；
// 其余非空字符串原样返回（未来实体类型不误伤）。
function resolveEntityType(record) {
  if (record === null || typeof record !== 'object') {
    return 'project';
  }
  const et = record.entityType;
  return typeof et === 'string' && et !== '' ? et : 'project';
}

// Resolve the entity type an op claims to operate on (v8 §4.1 + PR #11 review
// fix ⑥): undefined/null (absent) → 'project' (legacy op format compatibility);
// empty string or non-string → null (op is invalid — an explicit empty value
// must not pass validation and then silently become 'project').
// 解析操作声称的实体类型：缺失（undefined/null）→ 'project'（旧操作格式兼容）；
// 空字符串或非字符串 → null（操作非法——显式空值不得通过校验后再静默归 'project'）。
// 注：登记表内已落盘记录的空 entityType（历史遗留）仍由 resolveEntityType 按
// 'project' 读取（历史兼容），仅新入口（op 校验）拒绝空串。
function resolveOpEntityType(op) {
  const et = op && op.entityType;
  if (et === undefined || et === null) {
    return 'project';
  }
  if (typeof et !== 'string' || et === '') {
    return null;
  }
  return et;
}

// Enforce provenance defaults on records that arrive without them (legacy
// pushes, hand-written payloads). / 为缺少来源字段的记录补默认值（旧客户端推送、手工载荷）。
// Issue #7 (Schedule v8 §4.1 step ⑦): a record without a usable entityType
// defaults to 'project' — persisted records always carry an explicit type.
// 记录缺可用 entityType 时补 'project'——落盘记录始终携带显式实体类型。
function normalizeTask(t, revision, deleted) {
  const record = (t && typeof t === 'object') ? t : {};
  record.revision = revision;
  record.deleted = deleted;
  if (typeof record.entityType !== 'string' || record.entityType === '') {
    record.entityType = 'project';
  }
  if (typeof record.origin !== 'string' || record.origin === '') {
    record.origin = 'user';
  }
  if (typeof record.lastModifiedBy !== 'string' || record.lastModifiedBy === '') {
    record.lastModifiedBy = record.origin;
  }
  if (typeof record.updatedAt !== 'string') {
    record.updatedAt = new Date().toISOString();
  }
  return record;
}

function rememberOpId(opId) {
  processedOpIds.push(opId);
  while (processedOpIds.length > OPID_WINDOW) {
    processedOpIds.shift();
  }
}

// POST /agent/tasks/ops — batch operations with per-op revision checks.
// Issue #7 (Schedule v8 §4.1): nine-step pipeline with entity-type guards —
// ① basic validation ② op entityType resolution (absent → 'project',
// empty string or non-string → invalid, PR #11 fix ⑥) ③ opId idempotency
// ④ locate record + stored type ⑤ type guard (op type ≠ stored type →
// invalid, rejected with a log) ⑥a payload must be a non-null, non-array
// object ⑥b payload entityType absent → filled with op type, explicit
// mismatch → invalid ⑦ normalizeTask (missing entityType → 'project') ⑧
// persist. Invariant: the persisted record's entityType always equals the
// op's resolved type.
// POST /agent/tasks/ops —— 批量操作，逐条按版本校验（applied/conflict/duplicate/invalid）。
// 九步流水线（含实体类型守卫）：①基础校验 ②操作实体类型解析（缺失→'project'，
// 空串/非字符串→invalid，PR #11 修复⑥）③opId 幂等 ④定位记录与已存类型
// ⑤类型守卫（操作类型≠已存类型 →invalid 并留拒绝日志）⑥a payload 须为非 null
// 非数组对象 ⑥b payload 的 entityType 缺失→补操作类型，显式不一致→invalid
// ⑦normalizeTask（缺失补 'project'）⑧落盘。
// 不变量：落盘记录的 entityType 恒等于操作的解析类型。
function handleTaskOps(req, res) {
  return readBody(req)
    .then((body) => {
      let deviceId = '';
      let ops = [];
      try {
        const parsed = JSON.parse(body);
        if (parsed && Array.isArray(parsed.ops)) {
          ops = parsed.ops;
        }
        if (parsed && typeof parsed.deviceId === 'string') {
          deviceId = parsed.deviceId;
        }
      } catch (e) {
        // fall through to empty ops / 解析失败按空操作集处理
      }
      const results = [];
      let appliedCount = 0;
      for (const op of ops) {
        // ① basic field validation / 基础字段校验
        const opId = op && typeof op.opId === 'string' ? op.opId : '';
        const entityId = op && typeof op.entityId === 'string' ? op.entityId : '';
        const opType = op && typeof op.opType === 'string' ? op.opType : '';
        const baseRev = op && typeof op.baseRev === 'number' && op.baseRev >= 0 ? Math.floor(op.baseRev) : -1;
        const newRev = op && typeof op.newRev === 'number' && op.newRev >= 1 ? Math.floor(op.newRev) : -1;
        if (opId === '' || entityId === '' || baseRev < 0 || newRev < 0 ||
          (opType !== 'upsert' && opType !== 'delete')) {
          results.push({ opId: opId, entityId: entityId, status: 'invalid', revision: 0 });
          continue;
        }
        // ② op entityType: absent → 'project' (legacy ops), non-string → invalid.
        // ② 操作实体类型：缺失 → 'project'（旧格式操作），非字符串 → invalid。
        const opEntityType = resolveOpEntityType(op);
        if (opEntityType === null) {
          results.push({ opId: opId, entityId: entityId, status: 'invalid', revision: 0 });
          continue;
        }
        // ③ opId idempotency window / opId 幂等窗口
        if (processedOpIds.indexOf(opId) >= 0) {
          results.push({ opId: opId, entityId: entityId, status: 'duplicate', revision: 0 });
          continue;
        }
        // ④ locate the record and its persisted type / 定位记录及其落盘类型
        const stored = findTask(entityId);
        const storedEntityType = resolveEntityType(stored);
        const storedRev = stored === null ? 0 : (typeof stored.revision === 'number' ? stored.revision : 1);
        // ⑤ type guard: an op may only operate on a record of its own entity
        // type. Mismatch → invalid (rejected, logged); never silently applied
        // across types (prevents a project edit from clobbering a schedule).
        // ⑤ 类型守卫：操作只允许作用于同类型记录。不一致 → invalid（拒绝并留日志），
        // 绝不跨类型静默改写（防止项目编辑覆盖日程记录）。
        if (stored !== null && opEntityType !== storedEntityType) {
          console.log('[GNX] task op rejected (entity type mismatch): entityId=' + entityId +
            ', opEntityType=' + opEntityType + ', storedEntityType=' + storedEntityType + ', opId=' + opId);
          results.push({ opId: opId, entityId: entityId, status: 'invalid', revision: 0 });
          continue;
        }
        if (stored !== null && storedRev === baseRev && opType === 'delete') {
          stored.deleted = true;
          stored.revision = newRev;
          stored.lastModifiedBy = (op.actor === 'agent' || op.actor === 'system') ? op.actor : 'user';
          stored.updatedAt = new Date().toISOString();
          registryRev += 1;
          rememberOpId(opId);
          appliedCount += 1;
          results.push({ opId: opId, entityId: entityId, status: 'applied', revision: newRev });
          continue;
        }
        if (stored !== null && storedRev !== baseRev) {
          results.push({
            opId: opId, entityId: entityId, status: 'conflict',
            revision: storedRev, currentRev: storedRev, currentRecord: stored,
          });
          continue;
        }
        if (stored === null && baseRev !== 0) {
          // No record but the client expected one: surface as conflict (currentRev 0).
          // 记录不存在但客户端以为存在：按冲突返回（currentRev 0）。
          results.push({ opId: opId, entityId: entityId, status: 'conflict', revision: 0, currentRev: 0, currentRecord: null });
          continue;
        }
        if (opType === 'delete') {
          // stored === null && baseRev === 0: nothing to delete; idempotent no-op apply.
          // 记录不存在且 baseRev 为 0：无可删，幂等空应用。
          registryRev += 1;
          rememberOpId(opId);
          appliedCount += 1;
          results.push({ opId: opId, entityId: entityId, status: 'applied', revision: newRev });
          continue;
        }
        // ⑥a upsert payload must be a non-null, non-array object (v8 §4.1):
        // primitives/arrays carry no entity fields and must not be persisted.
        // ⑥a upsert 载荷须为非 null 非数组对象：原始值/数组不含实体字段，不得落盘。
        if (op.payload === null || typeof op.payload !== 'object' || Array.isArray(op.payload)) {
          results.push({ opId: opId, entityId: entityId, status: 'invalid', revision: 0 });
          continue;
        }
        // ⑥b payload entityType: absent → filled with the op's resolved type;
        // explicitly present but different → invalid (rejected, logged).
        // ⑥b 载荷实体类型：缺失 → 补操作解析类型；显式但不一致 → invalid（拒绝并留日志）。
        const payloadEntityType = op.payload.entityType;
        if (payloadEntityType === undefined || payloadEntityType === null || payloadEntityType === '') {
          op.payload.entityType = opEntityType;
        } else if (payloadEntityType !== opEntityType) {
          console.log('[GNX] task op rejected (payload entity type mismatch): entityId=' + entityId +
            ', opEntityType=' + opEntityType + ', payloadEntityType=' + String(payloadEntityType) + ', opId=' + opId);
          results.push({ opId: opId, entityId: entityId, status: 'invalid', revision: 0 });
          continue;
        }
        // ⑦⑧ normalize + persist (opType === 'upsert' with matching base revision
        // or fresh create at baseRev 0) / 归一化并落盘（版本匹配的 upsert 或 baseRev 0 新建）
        const record = normalizeTask(op.payload, newRev, false);
        record.id = entityId;
        // Issue #4 backward compatibility: an old client (pre-done payload) edits the
        // task without done/doneAt fields. Preserve the stored completion state instead
        // of letting the field-less payload wipe it. New clients always send done.
        // 旧客户端（不支持完成状态）编辑时载荷不含 done/doneAt：从既有记录保留完成态，
        // 防止旧客户端的普通编辑误清 done=true；新客户端载荷必含 done，按载荷为准。
        if (typeof record.done !== 'boolean' && typeof record.doneAt !== 'string' && stored !== null) {
          record.done = stored.done === true;
          record.doneAt = typeof stored.doneAt === 'string' ? stored.doneAt : '';
        }
        if (stored === null) {
          agentTasks.push(record);
        } else {
          agentTasks[agentTasks.indexOf(stored)] = record;
        }
        registryRev += 1;
        rememberOpId(opId);
        appliedCount += 1;
        results.push({ opId: opId, entityId: entityId, status: 'applied', revision: newRev });
      }
      if (appliedCount > 0) {
        agentTasksSyncedAt = new Date().toISOString();
        persistTasksToDisk();
        console.log('[GNX] task ops applied: ' + appliedCount + '/' + ops.length + ' op(s), registryRev=' + registryRev + ', deviceId=' + (deviceId || '?'));
      }
      return send(res, 200, { results: results, registryRev: registryRev });
    })
    .catch(() => sendError(res, 413, 'BODY_TOO_LARGE', 'Request body exceeds 64KB.'));
}

function handleTaskRoutes(req, res, url) {
  if (url.pathname === '/agent/tasks/ops') {
    if (req.method === 'POST') {
      return handleTaskOps(req, res);
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.');
  }
  if (url.pathname !== '/agent/tasks') {
    return false;
  }
  if (req.method === 'GET') {
    return send(res, 200, { tasks: agentTasks, registryRev: registryRev, syncedAt: agentTasksSyncedAt });
  }
  if (req.method === 'POST') {
    // Deprecated legacy full-replacement sync (task-sync.md §6). Kept during
    // the v0.3 transition; records are normalized with revision bookkeeping.
    // Issue #4: an old client full-syncing without done/doneAt fields must not
    // wipe stored completion state — preserve per id, same rule as /ops.
    // 已废弃的全量替换同步（task-sync.md 第 6 节）。过渡期保留；记录补齐版本记账。
    // 旧客户端全量同步载荷不含 done/doneAt 时不得清掉已存完成态——按 id 保留，
    // 与 /agent/tasks/ops 同一规则。
    return readBody(req)
      .then((body) => {
        let tasks = [];
        try {
          const parsed = JSON.parse(body);
          if (Array.isArray(parsed.tasks)) {
            tasks = parsed.tasks;
          }
        } catch (e) {
          // fall through to validation below / 交由下方校验处理
        }
        // Issue #7 (Schedule v8 §3): refuse the legacy whole-table replacement
        // when the registry already holds data such a client cannot represent —
        // otherwise the replace would silently wipe it. Refused when any
        // schedule record, tombstone, or unknown entity type is present.
        // 全量替换同步在登记表已含旧客户端无法表达的数据时拒绝，防止整表 map 替换
        // 静默清空：存在任一日程记录 / 墓碑 / 未知实体类型 → 409。
        if (agentTasks.some((t) => resolveEntityType(t) === 'schedule')) {
          return sendError(res, 409, 'SCHEDULE_RECORDS_PRESENT', 'Legacy full-table sync refused: registry contains schedule records.');
        }
        if (agentTasks.some((t) => t.deleted === true)) {
          return sendError(res, 409, 'TOMBSTONES_PRESENT', 'Legacy full-table sync refused: registry contains tombstones.');
        }
        if (agentTasks.some((t) => {
          const et = resolveEntityType(t);
          return et !== 'project' && et !== 'schedule';
        })) {
          return sendError(res, 409, 'UNKNOWN_ENTITY_TYPES_PRESENT', 'Legacy full-table sync refused: registry contains unknown entity types.');
        }
        const prevById = {};
        for (const t of agentTasks) {
          prevById[t.id] = t;
        }
        agentTasks = tasks.map((t) => {
          const record = normalizeTask(t, typeof t.revision === 'number' && t.revision >= 1 ? t.revision : 1, false);
          const prev = prevById[record.id];
          if (typeof record.done !== 'boolean' && typeof record.doneAt !== 'string' && prev !== undefined) {
            record.done = prev.done === true;
            record.doneAt = typeof prev.doneAt === 'string' ? prev.doneAt : '';
          }
          return record;
        });
        agentTasksSyncedAt = new Date().toISOString();
        registryRev += 1;
        persistTasksToDisk();
        console.log('[GNX] agent tasks synced (legacy): ' + agentTasks.length + ' item(s) at ' + agentTasksSyncedAt);
        return send(res, 200, { ok: true, count: agentTasks.length, syncedAt: agentTasksSyncedAt });
      })
      .catch(() => sendError(res, 413, 'BODY_TOO_LARGE', 'Request body exceeds 64KB.'));
  }
  return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.');
}

// Restore the mirrored registry before the server starts accepting requests.
// 服务开始受理请求前恢复镜像登记表。
loadTasksFromDisk();

// Storage Node prototype: its own data dir (files + index), never mixed with tasks.json.
// Storage Node 原型：独立数据目录（文件 + 索引），绝不与 tasks.json 混用。
const STORAGE_DIR = process.env.GNX_STORAGE_DIR && process.env.GNX_STORAGE_DIR !== ''
  ? process.env.GNX_STORAGE_DIR
  : path.join(DATA_DIR, 'files-root');
const STORAGE_UPLOAD_MAX_BYTES = Number(process.env.GNX_STORAGE_CHUNK_MAX_BYTES) > 0
  ? Number(process.env.GNX_STORAGE_CHUNK_MAX_BYTES)
  : 64 * 1024 * 1024;
const storageStore = new FileStore({ dataDir: STORAGE_DIR, uploadMaxBytes: STORAGE_UPLOAD_MAX_BYTES });
const STORAGE_MAX_BYTES = Number(process.env.GNX_STORAGE_MAX_BYTES) > 0
  ? Number(process.env.GNX_STORAGE_MAX_BYTES)
  : 16 * 1024 * 1024;
storageStore.maxBytes = STORAGE_MAX_BYTES;
const clipboardStore = new ClipboardStore({ dataDir: DATA_DIR });
const ddnsScheduler = new DdnsScheduler(networkStore);

let httpsServer = null;
let httpsRuntime = { active: false, port: 0, lastError: '' };

function stopHttpsServer() {
  return new Promise((resolve) => {
    if (!httpsServer) {
      httpsRuntime = { active: false, port: 0, lastError: '' };
      resolve();
      return;
    }
    const closing = httpsServer;
    httpsServer = null;
    closeAllClipboardStreams();
    closing.close(() => resolve());
  });
}

function requestHandler(req, res) {
  let url;
  try {
    url = new URL(req.url, 'http://localhost');
  } catch (e) {
    return sendError(res, 400, 'BAD_REQUEST', 'Malformed URL.');
  }

  // Unauthenticated liveness probe. / 无需鉴权的存活探测。
  if (url.pathname === '/health') {
    if (req.method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.');
    }
    return send(res, 200, { status: 'ok' });
  }

  // Bearer token check for everything else. / 其余路径一律校验 Bearer token。
  const auth = req.headers['authorization'] || '';
  if (auth !== 'Bearer ' + networkStore.effectiveToken()) {
    return sendError(res, 401, 'UNAUTHORIZED', 'Missing or invalid token.');
  }

  if (AGENT_ROUTE_RE.test(url.pathname)) {
    handleAgentRoutes(req, res, url);
    return;
  }

  if (handleTaskRoutes(req, res, url)) {
    return;
  }

  if (handleStorageRoutes(req, res, url, {
    store: storageStore,
    send: send,
    sendError: sendError,
  })) {
    return;
  }

  if (handleClipboardRoutes(req, res, url, {
    store: clipboardStore,
    send: send,
    sendError: sendError,
  })) {
    return;
  }

  if (handleNetworkRoutes(req, res, url, {
    configStore: networkStore,
    send: send,
    sendError: sendError,
    getHttpsRuntime: () => httpsRuntime,
    reloadNetworkRuntime: reloadNetworkRuntime,
  })) {
    return;
  }

  if (url.pathname === '/workspace/status') {
    if (req.method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.');
    }
    return send(res, 200, {
      workspaceName: 'Gravity Nexus',
      version: API_VERSION,
      phase: PHASE,
      serverTime: new Date().toISOString(),
    });
  }

  return sendError(res, 404, 'NOT_FOUND', 'Unknown path: ' + url.pathname);
}

async function reloadNetworkRuntime() {
  const cfg = networkStore.load();
  ddnsScheduler.restart();
  if (cfg.publicAccess.enabled && cfg.publicAccess.ddns.enabled) {
    ddnsScheduler.triggerSafe();
  }

  await stopHttpsServer();
  const pa = cfg.publicAccess;
  if (!pa.enabled) {
    return;
  }

  const creds = resolveActiveCertFiles(networkStore);
  if (!creds) {
    httpsRuntime = {
      active: false,
      port: pa.httpsPort,
      lastError: pa.tlsMode === 'acme_dns01'
        ? '尚未签发 HTTPS 证书，请先点击「签发 / 续期证书」'
        : '自定义证书路径无效或读取失败',
    };
    return;
  }

  await new Promise((resolve) => {
    let srv;
    try {
      srv = https.createServer({ key: creds.key, cert: creds.cert }, requestHandler);
      srv.requestTimeout = 0;
    } catch (err) {
      httpsRuntime = { active: false, port: pa.httpsPort, lastError: err.message };
      resolve();
      return;
    }
    srv.on('error', (err) => {
      httpsRuntime = { active: false, port: pa.httpsPort, lastError: err.message };
      if (httpsServer === srv) {
        httpsServer = null;
      }
      resolve();
    });
    srv.listen(pa.httpsPort, '0.0.0.0', () => {
      httpsServer = srv;
      httpsRuntime = { active: true, port: pa.httpsPort, lastError: '' };
      console.log('[GNX] public HTTPS listening on 0.0.0.0:' + pa.httpsPort);
      resolve();
    });
  });
}

const server = http.createServer(requestHandler);
server.requestTimeout = 0;

server.listen(LISTEN_PORT, '0.0.0.0', () => {
  console.log('[GNX] backend prototype listening on 0.0.0.0:' + LISTEN_PORT + ' (' + PHASE + ')');
  reloadNetworkRuntime().catch((err) => {
    console.error('[GNX] failed to initialize public HTTPS runtime: ' + (err && err.message ? err.message : String(err)));
  });
});

// Auto-renew DNS-01 certificate every 12h when public HTTPS is enabled.
const certRenewTimer = setInterval(() => {
  if (needsAutoRenew(networkStore)) {
    issueCertificateDns01(networkStore)
      .then(() => reloadNetworkRuntime())
      .catch(() => {});
  }
}, 12 * 60 * 60 * 1000);
if (certRenewTimer.unref) {
  certRenewTimer.unref();
}

function gracefulShutdown() {
  ddnsScheduler.stop();
  clearInterval(certRenewTimer);
  closeAllClipboardStreams();
  stopHttpsServer().finally(() => {
    server.close(() => process.exit(0));
  });
}

process.on('SIGTERM', gracefulShutdown);
process.on('SIGINT', gracefulShutdown);

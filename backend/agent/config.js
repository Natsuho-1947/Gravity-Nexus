/**
 * Persistent Agent Hub configuration (OpenClaw gateway, DeepSeek BYOK, and default provider).
 * Agent 引擎配置存储（无 UI 变更）：
 * - mock: 原型/无外接模型模式（始终可用）
 * - openclaw: 自托管 OpenClaw 网关（永久免费）
 * - deepseek_byok: 仅需 API Key 即可运行的轻量化内置 Agent（默认 DeepSeek API，永久免费不扣 GNX Token）
 * - gnx_agent: 订阅版开箱 GNX Agent（托管 DeepSeek Token 池，按月度配额计量）
 */
'use strict';

const fs = require('fs');
const path = require('path');

const VALID_PROVIDERS = ['mock', 'openclaw', 'deepseek_byok', 'gnx_agent'];
const DEFAULT_DEEPSEEK_BASE_URL = 'https://api.deepseek.com';
const DEFAULT_DEEPSEEK_MODEL = 'deepseek-chat';
const DEFAULT_SYSTEM_PROMPT =
  'You are the Gravity Nexus (GNX) workspace assistant. Respond clearly and concisely in the user language.';

function cleanStr(v, maxLen = 512) {
  return typeof v === 'string' ? v.trim().slice(0, maxLen) : '';
}

function defaultAgentConfig() {
  return {
    defaultProvider: 'mock',
    byok: {
      baseUrl: DEFAULT_DEEPSEEK_BASE_URL,
      model: DEFAULT_DEEPSEEK_MODEL,
      apiKey: '',
      systemPrompt: DEFAULT_SYSTEM_PROMPT,
    },
    openclaw: {
      gatewayUrl: '',
      gatewayToken: '',
      agentId: 'main',
    },
    hostedDeepSeek: {
      baseUrl: DEFAULT_DEEPSEEK_BASE_URL,
      model: DEFAULT_DEEPSEEK_MODEL,
      apiKey: '',
      systemPrompt: DEFAULT_SYSTEM_PROMPT,
    },
  };
}

function normalizeAgentConfig(raw) {
  const base = defaultAgentConfig();
  const src = raw && typeof raw === 'object' ? raw : {};
  if (VALID_PROVIDERS.includes(src.defaultProvider)) {
    base.defaultProvider = src.defaultProvider;
  }

  const byok = src.byok && typeof src.byok === 'object' ? src.byok : {};
  base.byok.baseUrl = cleanStr(byok.baseUrl, 512) || DEFAULT_DEEPSEEK_BASE_URL;
  base.byok.model = cleanStr(byok.model, 128) || DEFAULT_DEEPSEEK_MODEL;
  base.byok.apiKey = cleanStr(byok.apiKey, 512);
  base.byok.systemPrompt = cleanStr(byok.systemPrompt, 4096) || DEFAULT_SYSTEM_PROMPT;

  const oc = src.openclaw && typeof src.openclaw === 'object' ? src.openclaw : {};
  base.openclaw.gatewayUrl = cleanStr(oc.gatewayUrl, 512);
  base.openclaw.gatewayToken = cleanStr(oc.gatewayToken, 512);
  base.openclaw.agentId = cleanStr(oc.agentId, 64) || 'main';

  const hd = src.hostedDeepSeek && typeof src.hostedDeepSeek === 'object' ? src.hostedDeepSeek : {};
  base.hostedDeepSeek.baseUrl = cleanStr(hd.baseUrl, 512) || DEFAULT_DEEPSEEK_BASE_URL;
  base.hostedDeepSeek.model = cleanStr(hd.model, 128) || DEFAULT_DEEPSEEK_MODEL;
  base.hostedDeepSeek.apiKey = cleanStr(hd.apiKey, 512);
  base.hostedDeepSeek.systemPrompt = cleanStr(hd.systemPrompt, 4096) || DEFAULT_SYSTEM_PROMPT;

  return base;
}

function writeFileAtomic(filePath, content) {
  const dir = path.dirname(filePath);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  const tmp = filePath + '.tmp';
  fs.writeFileSync(tmp, content, { encoding: 'utf8', mode: 0o600 });
  fs.renameSync(tmp, filePath);
}

class AgentConfigStore {
  constructor(options) {
    const opts = options || {};
    this.dataDir = opts.dataDir;
    this.filePath = path.join(this.dataDir, 'agent_config.json');
    this.config = this.load();
  }

  load() {
    try {
      const raw = fs.readFileSync(this.filePath, 'utf8');
      this.config = normalizeAgentConfig(JSON.parse(raw));
    } catch (e) {
      this.config = defaultAgentConfig();
    }
    return this.config;
  }

  save(nextConfig) {
    const normalized = normalizeAgentConfig(nextConfig);
    this.config = normalized;
    writeFileAtomic(this.filePath, JSON.stringify(normalized, null, 2));
    return this.config;
  }

  update(patch) {
    const current = JSON.parse(JSON.stringify(this.load()));
    const src = patch && typeof patch === 'object' ? patch : {};
    if (typeof src.defaultProvider === 'string' && VALID_PROVIDERS.includes(src.defaultProvider)) {
      current.defaultProvider = src.defaultProvider;
    }
    const mergeSub = (target, incoming, secretKey) => {
      if (!incoming || typeof incoming !== 'object') return;
      for (const k of Object.keys(incoming)) {
        if (k === secretKey && incoming[k] === '' && src.keepExistingSecrets) {
          continue;
        }
        if (incoming[k] !== undefined) {
          target[k] = incoming[k];
        }
      }
    };
    mergeSub(current.byok, src.byok, 'apiKey');
    mergeSub(current.openclaw, src.openclaw, 'gatewayToken');
    mergeSub(current.hostedDeepSeek, src.hostedDeepSeek, 'apiKey');
    return this.save(current);
  }

  redactedView() {
    const c = JSON.parse(JSON.stringify(this.load()));
    const hasByokKey = c.byok.apiKey !== '' || Boolean(process.env.GNX_BYOK_API_KEY);
    const hasOpenClawToken = c.openclaw.gatewayToken !== '' || Boolean(process.env.GNX_OPENCLAW_TOKEN);
    const hasHostedKey = c.hostedDeepSeek.apiKey !== '' || Boolean(process.env.GNX_DEEPSEEK_API_KEY);
    c.byok.apiKey = '';
    c.byok.hasApiKey = hasByokKey;
    c.openclaw.gatewayToken = '';
    c.openclaw.hasToken = hasOpenClawToken;
    delete c.hostedDeepSeek.apiKey;
    c.hostedDeepSeek.hasApiKey = hasHostedKey;
    return c;
  }
}

module.exports = {
  VALID_PROVIDERS,
  DEFAULT_DEEPSEEK_BASE_URL,
  DEFAULT_DEEPSEEK_MODEL,
  AgentConfigStore,
  normalizeAgentConfig,
};

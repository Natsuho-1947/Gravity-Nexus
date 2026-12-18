/**
 * Persistent Agent Hub configuration (OpenClaw gateway + default provider).
 * Agent 引擎配置存储（无 UI 变更）：
 * - mock: 原型/无外接 Agent 模式（始终可用）
 * - openclaw: 自托管 OpenClaw 网关（目前个人 AI 唯一接入选项，永久免费）
 * 注：自研 Harness（gnx_agent）待基础云端同步功能全量完成后再接入。
 */
'use strict';

const fs = require('fs');
const path = require('path');

const VALID_PROVIDERS = ['mock', 'openclaw'];

function cleanStr(v, maxLen = 512) {
  return typeof v === 'string' ? v.trim().slice(0, maxLen) : '';
}

function defaultAgentConfig() {
  return {
    defaultProvider: 'mock',
    openclaw: {
      gatewayUrl: '',
      gatewayToken: '',
      agentId: 'main',
    },
  };
}

function normalizeAgentConfig(raw) {
  const base = defaultAgentConfig();
  const src = raw && typeof raw === 'object' ? raw : {};
  if (VALID_PROVIDERS.includes(src.defaultProvider)) {
    base.defaultProvider = src.defaultProvider;
  }

  const oc = src.openclaw && typeof src.openclaw === 'object' ? src.openclaw : {};
  base.openclaw.gatewayUrl = cleanStr(oc.gatewayUrl, 512);
  base.openclaw.gatewayToken = cleanStr(oc.gatewayToken, 512);
  base.openclaw.agentId = cleanStr(oc.agentId, 64) || 'main';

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
    if (src.openclaw && typeof src.openclaw === 'object') {
      const keepSecrets = Boolean(src.keepExistingSecrets || src.openclaw.keepExistingSecrets);
      for (const k of Object.keys(src.openclaw)) {
        if (k === 'keepExistingSecrets') continue;
        if (k === 'gatewayToken' && src.openclaw[k] === '' && keepSecrets) {
          continue;
        }
        if (src.openclaw[k] !== undefined) {
          current.openclaw[k] = src.openclaw[k];
        }
      }
    }
    return this.save(current);
  }

  redactedView() {
    const c = JSON.parse(JSON.stringify(this.load()));
    const hasOpenClawToken = c.openclaw.gatewayToken !== '' || Boolean(process.env.GNX_OPENCLAW_TOKEN);
    c.openclaw.gatewayToken = '';
    c.openclaw.hasToken = hasOpenClawToken;
    return c;
  }
}

module.exports = {
  VALID_PROVIDERS,
  AgentConfigStore,
  normalizeAgentConfig,
};

/**
 * Unified GNX Agent Providers:
 * - mock: Built-in zero-cost stub (active by default when no Agent key/gateway is set)
 * - openclaw: Self-hosted OpenClaw gateway over OpenAI-compatible SSE (always free)
 * - deepseek_byok: Lightweight API-only DeepSeek/OpenAI-compatible Agent using user's own API key (free)
 * - gnx_agent: Hosted out-of-box GNX Agent backed by managed DeepSeek API & monthly token quota (subscription)
 */
'use strict';

const http = require('http');
const https = require('https');
const { URL } = require('url');
const { DEFAULT_DEEPSEEK_BASE_URL, DEFAULT_DEEPSEEK_MODEL } = require('./config');

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function resolveChatEndpoint(baseUrl) {
  const clean = String(baseUrl || DEFAULT_DEEPSEEK_BASE_URL).trim().replace(/\/+$/, '');
  if (clean.endsWith('/chat/completions')) {
    return clean;
  }
  if (clean.endsWith('/v1')) {
    return clean + '/chat/completions';
  }
  return clean + '/chat/completions';
}

function buildConversationMessages(session, latestContent, systemPrompt) {
  const out = [];
  if (systemPrompt) {
    out.push({ role: 'system', content: systemPrompt });
  }
  const history = Array.isArray(session.messages) ? session.messages : [];
  for (const m of history) {
    if (!m || m.status === 'failed' || m.status === 'streaming') continue;
    if ((m.role === 'user' || m.role === 'assistant') && typeof m.content === 'string' && m.content !== '') {
      out.push({ role: m.role, content: m.content });
    }
  }
  const last = out[out.length - 1];
  if (!last || last.role !== 'user' || last.content !== latestContent) {
    out.push({ role: 'user', content: latestContent });
  }
  return out;
}

function estimateTokens(messages, outputText) {
  let inChars = 0;
  for (const m of messages) {
    inChars += String(m.content || '').length;
  }
  const promptTokens = Math.max(1, Math.ceil(inChars / 3));
  const completionTokens = Math.max(1, Math.ceil(String(outputText || '').length / 3));
  return {
    promptTokens,
    completionTokens,
    totalTokens: promptTokens + completionTokens,
  };
}

function streamOpenAICompatibleChat(opts) {
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(opts.endpoint);
    } catch (e) {
      reject(new Error('Invalid LLM endpoint URL: ' + opts.endpoint));
      return;
    }

    const bodyObj = {
      model: opts.model || DEFAULT_DEEPSEEK_MODEL,
      messages: opts.messages,
      stream: true,
      stream_options: { include_usage: true },
    };
    const payload = Buffer.from(JSON.stringify(bodyObj), 'utf8');
    const transport = parsed.protocol === 'http:' ? http : https;
    const headers = {
      'Content-Type': 'application/json',
      'Content-Length': String(payload.length),
      Accept: 'text/event-stream, application/json',
    };
    if (opts.apiKey) {
      headers.Authorization = 'Bearer ' + opts.apiKey;
    }
    if (opts.extraHeaders && typeof opts.extraHeaders === 'object') {
      Object.assign(headers, opts.extraHeaders);
    }

    let settled = false;
    let outputText = '';
    let usage = null;
    let sseBuf = '';

    const finishOk = () => {
      if (settled) return;
      settled = true;
      resolve({
        text: outputText,
        usage: usage || estimateTokens(opts.messages, outputText),
      });
    };

    const finishErr = (err) => {
      if (settled) return;
      settled = true;
      reject(err);
    };

    const req = transport.request(
      parsed,
      {
        method: 'POST',
        headers,
        timeout: opts.timeoutMs || 60000,
      },
      (res) => {
        const ctype = String(res.headers['content-type'] || '').toLowerCase();
        if (res.statusCode < 200 || res.statusCode >= 300) {
          const errChunks = [];
          res.on('data', (c) => errChunks.push(c));
          res.on('end', () => {
            const rawErr = Buffer.concat(errChunks).toString('utf8').slice(0, 400);
            finishErr(new Error('Upstream LLM HTTP ' + res.statusCode + ': ' + rawErr));
          });
          return;
        }

        if (!ctype.includes('text/event-stream')) {
          const jsonChunks = [];
          res.on('data', (c) => jsonChunks.push(c));
          res.on('end', () => {
            const raw = Buffer.concat(jsonChunks).toString('utf8');
            try {
              const obj = JSON.parse(raw);
              const msgText = obj && obj.choices && obj.choices[0] && obj.choices[0].message
                ? String(obj.choices[0].message.content || '')
                : '';
              if (obj && obj.usage) {
                usage = {
                  promptTokens: Number(obj.usage.prompt_tokens) || 0,
                  completionTokens: Number(obj.usage.completion_tokens) || 0,
                  totalTokens: Number(obj.usage.total_tokens) || 0,
                };
              }
              if (msgText && typeof opts.onDelta === 'function') {
                outputText += msgText;
                opts.onDelta(msgText);
              }
              finishOk();
            } catch (e) {
              finishErr(new Error('Malformed non-stream response from LLM endpoint.'));
            }
          });
          return;
        }

        const processLine = (line) => {
          const trimmed = line.trim();
          if (!trimmed || trimmed.startsWith(':')) return;
          if (!trimmed.startsWith('data:')) return;
          const payloadStr = trimmed.slice('data:'.length).trim();
          if (payloadStr === '[DONE]') {
            finishOk();
            return;
          }
          try {
            const chunk = JSON.parse(payloadStr);
            if (chunk && chunk.usage) {
              usage = {
                promptTokens: Number(chunk.usage.prompt_tokens) || 0,
                completionTokens: Number(chunk.usage.completion_tokens) || 0,
                totalTokens: Number(chunk.usage.total_tokens) || 0,
              };
            }
            const choice = chunk && Array.isArray(chunk.choices) ? chunk.choices[0] : null;
            const delta = choice && choice.delta ? choice.delta : null;
            const textPart = delta && typeof delta.content === 'string' && delta.content !== ''
              ? delta.content
              : (delta && typeof delta.reasoning_content === 'string' ? delta.reasoning_content : '');
            if (textPart) {
              outputText += textPart;
              if (typeof opts.onDelta === 'function') {
                opts.onDelta(textPart);
              }
            }
          } catch (e) {
            // Ignore partial/malformed SSE delta line without crashing stream.
          }
        };

        res.on('data', (chunk) => {
          sseBuf += chunk.toString('utf8');
          const lines = sseBuf.split(/\r?\n/);
          sseBuf = lines.pop() || '';
          for (const line of lines) {
            processLine(line);
          }
        });
        res.on('end', () => {
          if (sseBuf.trim() !== '') {
            processLine(sseBuf);
          }
          finishOk();
        });
      }
    );

    req.on('timeout', () => {
      req.destroy(new Error('PROVIDER_TIMEOUT'));
    });
    req.on('error', (err) => finishErr(err));
    req.write(payload);
    req.end();
  });
}

class MockProvider {
  constructor() {
    this.id = 'mock';
    this.capabilities = ['chat', 'streaming'];
  }

  isConfigured() {
    return true;
  }

  async processMessage(_session, content, emit) {
    emit({ type: 'task.update', taskState: 'running' });
    const reply =
      '收到："' + content + '"。\n' +
      '我是 Mock Provider，Agent Hub 的流式链路已打通。' +
      '也可接入自带 OpenClaw 网关、DeepSeek BYOK 密钥，或启用订阅版 GNX Agent。';
    for (const ch of reply) {
      emit({ type: 'message.delta', text: ch });
      await sleep(25);
    }
    emit({ type: 'task.update', taskState: 'succeeded' });
  }
}

class OpenClawProvider {
  constructor(agentConfigStore) {
    this.id = 'openclaw';
    this.capabilities = ['chat', 'streaming', 'memory', 'self_hosted'];
    this.agentConfigStore = agentConfigStore;
  }

  resolveSettings() {
    const cfg = this.agentConfigStore.load();
    const gatewayUrl = process.env.GNX_OPENCLAW_URL || cfg.openclaw.gatewayUrl || '';
    const gatewayToken = process.env.GNX_OPENCLAW_TOKEN || cfg.openclaw.gatewayToken || '';
    const agentId = cfg.openclaw.agentId || 'main';
    return { gatewayUrl, gatewayToken, agentId };
  }

  isConfigured() {
    return this.resolveSettings().gatewayUrl !== '';
  }

  async processMessage(session, content, emit, runtimeCtx) {
    const ents = runtimeCtx && runtimeCtx.authCtx ? runtimeCtx.authCtx.entitlements : null;
    if (ents && ents.openClaw === false) {
      throw new Error('OpenClaw integration is disabled for current plan.');
    }
    const settings = this.resolveSettings();
    if (!settings.gatewayUrl) {
      throw new Error('OpenClaw adapter is not configured on this host yet.');
    }

    const base = settings.gatewayUrl.replace(/\/+$/, '');
    const endpoint = base.endsWith('/chat/completions')
      ? base
      : (base.endsWith('/v1') ? base + '/chat/completions' : base + '/v1/chat/completions');
    const messages = buildConversationMessages(session, content, '');

    emit({ type: 'task.update', taskState: 'running' });
    await streamOpenAICompatibleChat({
      endpoint,
      apiKey: settings.gatewayToken,
      model: 'openclaw:' + settings.agentId,
      extraHeaders: { 'x-openclaw-session': 'gnx:' + session.id },
      messages,
      onDelta: (text) => emit({ type: 'message.delta', text }),
    });
    emit({ type: 'task.update', taskState: 'succeeded' });
  }
}

class DeepSeekByokProvider {
  constructor(agentConfigStore) {
    this.id = 'deepseek_byok';
    this.capabilities = ['chat', 'streaming', 'byok', 'deepseek'];
    this.agentConfigStore = agentConfigStore;
  }

  resolveSettings() {
    const cfg = this.agentConfigStore.load();
    const apiKey = process.env.GNX_BYOK_API_KEY || cfg.byok.apiKey || '';
    const baseUrl = process.env.GNX_BYOK_BASE_URL || cfg.byok.baseUrl || DEFAULT_DEEPSEEK_BASE_URL;
    const model = process.env.GNX_BYOK_MODEL || cfg.byok.model || DEFAULT_DEEPSEEK_MODEL;
    const systemPrompt = cfg.byok.systemPrompt || '';
    return { apiKey, baseUrl, model, systemPrompt };
  }

  isConfigured() {
    return this.resolveSettings().apiKey !== '';
  }

  async processMessage(session, content, emit, runtimeCtx) {
    const ents = runtimeCtx && runtimeCtx.authCtx ? runtimeCtx.authCtx.entitlements : null;
    if (ents && ents.byokAgent === false) {
      throw new Error('BYOK Agent is not permitted for current workspace.');
    }
    const settings = this.resolveSettings();
    if (!settings.apiKey) {
      throw new Error('DeepSeek BYOK API Key 未配置，请先在 /agent/config 填入个人 API Key。');
    }

    const endpoint = resolveChatEndpoint(settings.baseUrl);
    const messages = buildConversationMessages(session, content, settings.systemPrompt);
    emit({ type: 'task.update', taskState: 'running' });
    await streamOpenAICompatibleChat({
      endpoint,
      apiKey: settings.apiKey,
      model: settings.model,
      messages,
      onDelta: (text) => emit({ type: 'message.delta', text }),
    });
    emit({ type: 'task.update', taskState: 'succeeded' });
  }
}

class GnxHostedAgentProvider {
  constructor(agentConfigStore) {
    this.id = 'gnx_agent';
    this.capabilities = ['chat', 'streaming', 'hosted', 'deepseek', 'metered'];
    this.agentConfigStore = agentConfigStore;
  }

  resolveSettings() {
    const cfg = this.agentConfigStore.load();
    const apiKey = process.env.GNX_DEEPSEEK_API_KEY || cfg.hostedDeepSeek.apiKey || '';
    const baseUrl = process.env.GNX_DEEPSEEK_BASE_URL || cfg.hostedDeepSeek.baseUrl || DEFAULT_DEEPSEEK_BASE_URL;
    const model = process.env.GNX_DEEPSEEK_MODEL || cfg.hostedDeepSeek.model || DEFAULT_DEEPSEEK_MODEL;
    const systemPrompt = cfg.hostedDeepSeek.systemPrompt || '';
    return { apiKey, baseUrl, model, systemPrompt };
  }

  isConfigured() {
    return this.resolveSettings().apiKey !== '';
  }

  checkPreconditions(runtimeCtx) {
    const authCtx = runtimeCtx && runtimeCtx.authCtx;
    const workspace = runtimeCtx && runtimeCtx.workspace;
    if (!authCtx || !authCtx.entitlements || !authCtx.entitlements.hostedAgent) {
      const err = new Error('开箱 GNX Agent 需订阅 GNX Pro / Team（或改用免费 BYOK Key / 自建 OpenClaw）。');
      err.status = 402;
      err.code = 'SUBSCRIPTION_REQUIRED';
      throw err;
    }
    if (workspace && authCtx.entitlements.monthlyAgentTokens > 0) {
      workspace.usage.checkAgentAllowance(authCtx.entitlements.monthlyAgentTokens);
    }
    if (!this.isConfigured()) {
      const err = new Error('服务端托管 DeepSeek API Key 尚未配置。');
      err.status = 503;
      err.code = 'AGENT_NOT_CONFIGURED';
      throw err;
    }
  }

  async processMessage(session, content, emit, runtimeCtx) {
    this.checkPreconditions(runtimeCtx);
    const settings = this.resolveSettings();
    const endpoint = resolveChatEndpoint(settings.baseUrl);
    const messages = buildConversationMessages(session, content, settings.systemPrompt);

    emit({ type: 'task.update', taskState: 'running' });
    const result = await streamOpenAICompatibleChat({
      endpoint,
      apiKey: settings.apiKey,
      model: settings.model,
      messages,
      onDelta: (text) => emit({ type: 'message.delta', text }),
    });
    if (runtimeCtx && runtimeCtx.workspace && result && result.usage) {
      runtimeCtx.workspace.usage.recordAgentUsage(result.usage);
    }
    emit({ type: 'task.update', taskState: 'succeeded' });
  }
}

function createProviderRegistry(agentConfigStore) {
  return {
    mock: new MockProvider(),
    openclaw: new OpenClawProvider(agentConfigStore),
    deepseek_byok: new DeepSeekByokProvider(agentConfigStore),
    gnx_agent: new GnxHostedAgentProvider(agentConfigStore),
  };
}

module.exports = {
  resolveChatEndpoint,
  buildConversationMessages,
  streamOpenAICompatibleChat,
  MockProvider,
  OpenClawProvider,
  DeepSeekByokProvider,
  GnxHostedAgentProvider,
  createProviderRegistry,
};

/**
 * Unified GNX Agent Providers (OpenClaw + Mock fallback):
 * - mock: Built-in zero-cost stub (active by default when no OpenClaw gateway is set)
 * - openclaw: Self-hosted OpenClaw gateway over OpenAI-compatible SSE (always free)
 * Note: Self-built GNX Harness (gnx_agent) is intentionally deferred until core cloud/sync features finish.
 */
'use strict';

const http = require('http');
const https = require('https');
const { URL } = require('url');

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function resolveOpenClawEndpoint(gatewayUrl) {
  const base = String(gatewayUrl || '').trim().replace(/\/+$/, '');
  if (!base) {
    return '';
  }
  if (base.endsWith('/chat/completions')) {
    return base;
  }
  if (base.endsWith('/v1')) {
    return base + '/chat/completions';
  }
  return base + '/v1/chat/completions';
}

function buildConversationMessages(session, latestContent) {
  const out = [];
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

function streamOpenClawChat(opts) {
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(opts.endpoint);
    } catch (e) {
      reject(new Error('Invalid OpenClaw endpoint URL: ' + opts.endpoint));
      return;
    }

    const bodyObj = {
      model: opts.model,
      messages: opts.messages,
      stream: true,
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
    let sseBuf = '';

    const finishOk = () => {
      if (settled) return;
      settled = true;
      resolve({ text: outputText });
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
            finishErr(new Error('OpenClaw HTTP ' + res.statusCode + ': ' + rawErr));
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
              if (msgText && typeof opts.onDelta === 'function') {
                outputText += msgText;
                opts.onDelta(msgText);
              }
              finishOk();
            } catch (e) {
              finishErr(new Error('Malformed non-stream response from OpenClaw gateway.'));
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
            const choice = chunk && Array.isArray(chunk.choices) ? chunk.choices[0] : null;
            const delta = choice && choice.delta ? choice.delta : null;
            const textPart = delta && typeof delta.content === 'string' && delta.content !== ''
              ? delta.content
              : '';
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
      '当前运行在 Mock 模式；接入自建 OpenClaw 网关即可启用真实 Agent 能力。';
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
    this.capabilities = ['chat', 'streaming', 'memory', 'self_hosted', 'harness'];
    this.agentConfigStore = agentConfigStore;
  }

  resolveSettings() {
    const cfg = this.agentConfigStore ? this.agentConfigStore.load() : { openclaw: {} };
    const oc = cfg && cfg.openclaw ? cfg.openclaw : {};
    const gatewayUrl = process.env.GNX_OPENCLAW_URL || oc.gatewayUrl || '';
    const gatewayToken = process.env.GNX_OPENCLAW_TOKEN || oc.gatewayToken || '';
    const agentId = oc.agentId || 'main';
    return { gatewayUrl, gatewayToken, agentId };
  }

  isConfigured() {
    return this.resolveSettings().gatewayUrl !== '';
  }

  checkPreconditions(runtimeCtx) {
    const ents = runtimeCtx && runtimeCtx.authCtx ? runtimeCtx.authCtx.entitlements : null;
    if (ents && ents.openClaw === false) {
      const err = new Error('OpenClaw integration is disabled for current workspace.');
      err.status = 403;
      err.code = 'ENTITLEMENT_DISABLED';
      throw err;
    }
    if (!this.isConfigured()) {
      const err = new Error('OpenClaw 网关尚未配置，请先在 /agent/config 填入 gatewayUrl。');
      err.status = 503;
      err.code = 'AGENT_NOT_CONFIGURED';
      throw err;
    }
  }

  async processMessage(session, content, emit, runtimeCtx) {
    this.checkPreconditions(runtimeCtx);
    const settings = this.resolveSettings();
    const endpoint = resolveOpenClawEndpoint(settings.gatewayUrl);
    const messages = buildConversationMessages(session, content);

    emit({ type: 'task.update', taskState: 'running' });
    await streamOpenClawChat({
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

function createProviderRegistry(agentConfigStore) {
  return {
    mock: new MockProvider(),
    openclaw: new OpenClawProvider(agentConfigStore),
  };
}

module.exports = {
  resolveOpenClawEndpoint,
  buildConversationMessages,
  streamOpenClawChat,
  MockProvider,
  OpenClawProvider,
  createProviderRegistry,
};

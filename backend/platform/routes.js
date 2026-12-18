/**
 * Platform / Entitlements / Agent config HTTP routes (mounted by server.js after auth context resolution).
 * 平台能力、订阅配额与 Agent 配置路由：
 *   GET  /workspace/entitlements   查看当前工作空间订阅档位、功能权益、用量与活跃设备
 *   GET  /agent/providers          查看已注册 Agent 引擎与当前权益可用状态
 *   GET  /agent/config             查看脱敏 Agent 配置（OpenClaw / DeepSeek BYOK）
 *   POST /agent/config             更新 Agent 配置（仅宿主 token 可写）
 */
'use strict';

function readJson(req, onDone) {
  let raw = '';
  let size = 0;
  let aborted = false;
  req.on('data', (chunk) => {
    if (aborted) return;
    size += chunk.length;
    if (size > 65536) {
      aborted = true;
      req.destroy();
      onDone(new Error('Request body exceeds 64KB'), null);
      return;
    }
    raw += chunk;
  });
  req.on('end', () => {
    if (aborted) return;
    try {
      onDone(null, raw === '' ? {} : JSON.parse(raw));
    } catch (e) {
      onDone(new Error('Invalid JSON body'), null);
    }
  });
  req.on('error', (err) => {
    if (!aborted) {
      aborted = true;
      onDone(err, null);
    }
  });
}

function handlePlatformRoutes(req, res, url, deps) {
  const {
    authCtx,
    workspace,
    workspaceRegistry,
    agentConfigStore,
    providers,
    send,
    sendError,
  } = deps;

  if (url.pathname === '/workspace/entitlements') {
    if (req.method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.');
    }
    const usage = workspaceRegistry.usageSummary(authCtx.workspaceId, authCtx.entitlements);
    return send(res, 200, {
      workspaceId: authCtx.workspaceId,
      deploymentMode: authCtx.deploymentMode,
      plan: authCtx.plan,
      source: authCtx.source,
      expiresAt: authCtx.expiresAt,
      entitlements: authCtx.entitlements,
      usage,
      devices: workspace.devices.list(),
    });
  }

  if (url.pathname === '/agent/providers') {
    if (req.method !== 'GET') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET.');
    }
    const cfg = agentConfigStore.load();
    const list = Object.keys(providers).map((id) => {
      const p = providers[id];
      let allowedByPlan = true;
      if (id === 'openclaw') allowedByPlan = authCtx.entitlements.openClaw !== false;
      else if (id === 'deepseek_byok') allowedByPlan = authCtx.entitlements.byokAgent !== false;
      else if (id === 'gnx_agent') allowedByPlan = authCtx.entitlements.hostedAgent === true;
      return {
        id: p.id,
        capabilities: p.capabilities,
        configured: typeof p.isConfigured === 'function' ? p.isConfigured() : true,
        allowedByPlan,
        requiresSubscription: id === 'gnx_agent',
      };
    });
    const aiUsage = workspace.usage.summary();
    return send(res, 200, {
      defaultProvider: process.env.GNX_AGENT_PROVIDER || cfg.defaultProvider,
      providers: list,
      usage: {
        month: aiUsage.month,
        usedTokens: aiUsage.totalTokens,
        monthlyQuota: authCtx.entitlements.monthlyAgentTokens,
        requests: aiUsage.requests,
      },
    });
  }

  if (url.pathname === '/agent/config') {
    if (authCtx.source !== 'host_token') {
      return sendError(res, 403, 'HOST_ADMIN_ONLY', 'Agent host settings can only be managed by host owner.');
    }
    if (req.method === 'GET') {
      return send(res, 200, {
        config: agentConfigStore.redactedView(),
      });
    }
    if (req.method === 'POST') {
      readJson(req, (err, body) => {
        if (err) {
          return sendError(res, 400, 'BAD_REQUEST', err.message);
        }
        agentConfigStore.update(body);
        return send(res, 200, {
          ok: true,
          config: agentConfigStore.redactedView(),
        });
      });
      return true;
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.');
  }

  return false;
}

module.exports = {
  handlePlatformRoutes,
};

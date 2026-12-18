/**
 * Subscription entitlements, deployment mode, and signed workspace token verification.
 * 订阅权益与鉴权上下文：
 * - 自建模式（self_hosted，默认）：沿用本机 Bearer Token，全能力不限额，100% 向后兼容；
 * - 云托管/订阅模式：通过 HMAC-SHA256 签名凭证校验 workspaceId 与档位配额（free / pro / team）。
 * - 原则：自带 OpenClaw 与 BYOK（自有 API Key）永远免费不受订阅 token 池限制；
 *   订阅费对应云托管存储、免配置中继穿透与开箱 GNX Agent（DeepSeek token 池）。
 */
'use strict';

const crypto = require('crypto');

const WORKSPACE_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;

const PLAN_DEFS = Object.freeze({
  self_hosted: Object.freeze({
    plan: 'self_hosted',
    displayName: '自建 / 社区版',
    cloudRelay: false,
    hostedStorage: true,
    hostedAgent: false, // Self-hosted users can still opt-in via host env GNX_DEEPSEEK_API_KEY
    byokAgent: true,
    openClaw: true,
    lanSync: true,
    wanLucky: true,
    storageQuotaBytes: 0, // 0 = unlimited on self-hosted host
    maxFileVersions: 10,
    clipboardMaxHistory: 20,
    maxDevices: 0, // 0 = unlimited
    monthlyAgentTokens: 0, // 0 = unlimited / user-managed
  }),
  free: Object.freeze({
    plan: 'free',
    displayName: '云端基础版 (Free)',
    cloudRelay: false,
    hostedStorage: true,
    hostedAgent: false,
    byokAgent: true,
    openClaw: true,
    lanSync: true,
    wanLucky: true,
    storageQuotaBytes: 1024 * 1024 * 1024, // 1 GB
    maxFileVersions: 3,
    clipboardMaxHistory: 20,
    maxDevices: 3,
    monthlyAgentTokens: 0,
  }),
  pro: Object.freeze({
    plan: 'pro',
    displayName: 'GNX Pro',
    cloudRelay: true,
    hostedStorage: true,
    hostedAgent: true,
    byokAgent: true,
    openClaw: true,
    lanSync: true,
    wanLucky: true,
    storageQuotaBytes: 100 * 1024 * 1024 * 1024, // 100 GB
    maxFileVersions: 30,
    clipboardMaxHistory: 100,
    maxDevices: 0,
    monthlyAgentTokens: 5 * 1000 * 1000, // 5M DeepSeek tokens / month
  }),
  team: Object.freeze({
    plan: 'team',
    displayName: 'GNX Team',
    cloudRelay: true,
    hostedStorage: true,
    hostedAgent: true,
    byokAgent: true,
    openClaw: true,
    lanSync: true,
    wanLucky: true,
    storageQuotaBytes: 500 * 1024 * 1024 * 1024, // 500 GB
    maxFileVersions: 50,
    clipboardMaxHistory: 200,
    maxDevices: 0,
    monthlyAgentTokens: 20 * 1000 * 1000, // 20M DeepSeek tokens / month
  }),
});

class EntitlementError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

function normalizePlan(rawPlan, fallback = 'self_hosted') {
  if (typeof rawPlan === 'string' && Object.prototype.hasOwnProperty.call(PLAN_DEFS, rawPlan)) {
    return rawPlan;
  }
  return fallback;
}

function normalizeWorkspaceId(rawId) {
  if (typeof rawId === 'string' && WORKSPACE_ID_RE.test(rawId)) {
    return rawId;
  }
  return 'default';
}

function buildEntitlements(plan, overrides) {
  const canonical = normalizePlan(plan, 'self_hosted');
  const base = Object.assign({}, PLAN_DEFS[canonical]);
  const ov = overrides && typeof overrides === 'object' ? overrides : {};
  const boolKeys = ['cloudRelay', 'hostedStorage', 'hostedAgent', 'byokAgent', 'openClaw', 'lanSync', 'wanLucky'];
  for (const k of boolKeys) {
    if (typeof ov[k] === 'boolean') {
      base[k] = ov[k];
    }
  }
  const intKeys = ['storageQuotaBytes', 'maxFileVersions', 'clipboardMaxHistory', 'maxDevices', 'monthlyAgentTokens'];
  for (const k of intKeys) {
    if (typeof ov[k] === 'number' && Number.isFinite(ov[k]) && ov[k] >= 0) {
      base[k] = Math.floor(ov[k]);
    }
  }
  return base;
}

function base64UrlEncode(buf) {
  return Buffer.from(buf).toString('base64url');
}

function base64UrlDecode(str) {
  return Buffer.from(str, 'base64url');
}

function issueSignedEntitlementToken(claims, secret) {
  if (typeof secret !== 'string' || secret.length < 16) {
    throw new Error('Entitlement signing secret must be at least 16 characters.');
  }
  const c = claims && typeof claims === 'object' ? claims : {};
  const nowSec = Math.floor(Date.now() / 1000);
  const payload = {
    wid: normalizeWorkspaceId(c.workspaceId || c.wid || 'default'),
    plan: normalizePlan(c.plan, 'free'),
    iat: typeof c.iat === 'number' ? c.iat : nowSec,
    exp: typeof c.exp === 'number' ? c.exp : nowSec + 30 * 86400,
  };
  if (c.overrides && typeof c.overrides === 'object') {
    payload.overrides = c.overrides;
  }
  const bodyB64 = base64UrlEncode(JSON.stringify(payload));
  const sig = crypto.createHmac('sha256', secret).update(bodyB64).digest('base64url');
  return 'gnx_sub_' + bodyB64 + '.' + sig;
}

function verifySignedEntitlementToken(token, secret, nowSec = Math.floor(Date.now() / 1000)) {
  if (typeof token !== 'string' || !token.startsWith('gnx_sub_')) {
    return null;
  }
  if (typeof secret !== 'string' || secret.length < 16) {
    return null;
  }
  const raw = token.slice('gnx_sub_'.length);
  const dot = raw.indexOf('.');
  if (dot <= 0 || dot === raw.length - 1) {
    return null;
  }
  const bodyB64 = raw.slice(0, dot);
  const sigB64 = raw.slice(dot + 1);
  const expectedSig = crypto.createHmac('sha256', secret).update(bodyB64).digest('base64url');
  const sigBuf = Buffer.from(sigB64, 'utf8');
  const expBuf = Buffer.from(expectedSig, 'utf8');
  if (sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) {
    return null;
  }
  let parsed;
  try {
    parsed = JSON.parse(base64UrlDecode(bodyB64).toString('utf8'));
  } catch (e) {
    return null;
  }
  if (!parsed || typeof parsed !== 'object') {
    return null;
  }
  if (typeof parsed.exp !== 'number' || parsed.exp <= nowSec) {
    return { expired: true };
  }
  const wid = typeof parsed.wid === 'string' && WORKSPACE_ID_RE.test(parsed.wid) ? parsed.wid : '';
  if (!wid) {
    return null;
  }
  return {
    expired: false,
    workspaceId: wid,
    plan: normalizePlan(parsed.plan, 'free'),
    overrides: parsed.overrides && typeof parsed.overrides === 'object' ? parsed.overrides : null,
    expiresAt: new Date(parsed.exp * 1000).toISOString(),
  };
}

function resolveAuthContext(req, deps) {
  const auth = req && req.headers && typeof req.headers['authorization'] === 'string'
    ? req.headers['authorization'] : '';
  if (!auth.startsWith('Bearer ')) {
    return null;
  }
  const presented = auth.slice('Bearer '.length);
  const hostToken = deps.hostToken;
  const deploymentMode = deps.deploymentMode || 'self_hosted';
  const defaultPlan = normalizePlan(deps.defaultPlan, deploymentMode === 'cloud' ? 'free' : 'self_hosted');

  if (presented !== '' && presented === hostToken) {
    const overrides = deps.hostHasDeepSeekKey ? { hostedAgent: true } : undefined;
    return {
      workspaceId: 'default',
      plan: defaultPlan,
      deploymentMode,
      entitlements: buildEntitlements(defaultPlan, overrides),
      source: 'host_token',
      expiresAt: null,
    };
  }

  if (deps.licenseSecret) {
    const verified = verifySignedEntitlementToken(presented, deps.licenseSecret);
    if (verified && verified.expired) {
      return { expired: true };
    }
    if (verified && !verified.expired) {
      return {
        workspaceId: verified.workspaceId,
        plan: verified.plan,
        deploymentMode,
        entitlements: buildEntitlements(verified.plan, verified.overrides),
        source: 'signed_license',
        expiresAt: verified.expiresAt,
      };
    }
  }

  return null;
}

module.exports = {
  WORKSPACE_ID_RE,
  PLAN_DEFS,
  EntitlementError,
  normalizePlan,
  normalizeWorkspaceId,
  buildEntitlements,
  issueSignedEntitlementToken,
  verifySignedEntitlementToken,
  resolveAuthContext,
};

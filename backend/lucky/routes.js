/**
 * Network / Built-in Lucky management HTTP routes (mounted after Bearer auth).
 * 内置 Lucky 与公网接入管理路由：
 *   GET  /workspace/network                  查询脱敏网络配置、局域网地址、HTTPS 与证书状态
 *   POST /workspace/network                  更新公网开关/端口/HTTPS/DDNS 配置并热重载监听
 *   POST /workspace/network/generate-token   生成并持久化随机 32 位强访问令牌 GNX_TOKEN
 *   POST /workspace/network/ddns-run         立即触发一次内置 DDNS（可独立关闭）
 *   POST /workspace/network/cert-issue       通过 DNS-01 自动签发或续期 Let's Encrypt 证书
 *   POST /workspace/network/wan-probe        测试公网 https://域名:端口/health 连通与证书校验
 */
'use strict';

const https = require('https');
const { generateStrongToken, detectLanAddresses } = require('./config');
const { runDdnsOnce } = require('./ddns');
const { issueCertificateDns01, resolveActiveCertFiles } = require('./acme');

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

function buildStatusPayload(deps) {
  const { configStore, getHttpsRuntime } = deps;
  const cfg = configStore.load();
  const lanPort = configStore.effectiveLanPort();
  const pa = cfg.publicAccess;
  const cert = resolveActiveCertFiles(configStore);
  const rt = getHttpsRuntime();

  let publicUrl = '';
  if (pa.enabled && pa.domain) {
    publicUrl = pa.httpsPort === 443
      ? 'https://' + pa.domain
      : 'https://' + pa.domain + ':' + String(pa.httpsPort);
  }

  return {
    config: configStore.redactedView(),
    lanUrls: detectLanAddresses(lanPort),
    publicUrl,
    httpsActive: rt.active,
    httpsPort: rt.port,
    httpsError: rt.lastError,
    certReady: cert !== null,
    certDomain: cert ? (pa.domain || cert.info.subject) : '',
    certExpiresAt: cert ? cert.info.expiresAt : '',
  };
}

function probeHttpsHealth(targetUrl) {
  return new Promise((resolve) => {
    let parsed;
    try {
      parsed = new URL(targetUrl);
    } catch (e) {
      resolve({ ok: false, url: targetUrl, error: '无效的探测地址' });
      return;
    }
    const req = https.get(parsed, { timeout: 6000 }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve({
          ok: res.statusCode === 200 && text.includes('"ok"'),
          url: targetUrl,
          status: res.statusCode,
          error: res.statusCode === 200 ? '' : 'HTTP ' + res.statusCode,
        });
      });
    });
    req.on('timeout', () => {
      req.destroy();
      resolve({ ok: false, url: targetUrl, error: '连接超时：请检查路由器端口转发与防火墙' });
    });
    req.on('error', (err) => {
      resolve({ ok: false, url: targetUrl, error: err && err.message ? err.message : String(err) });
    });
  });
}

function handleNetworkRoutes(req, res, url, deps) {
  const { configStore, send, sendError, reloadNetworkRuntime } = deps;

  if (url.pathname === '/workspace/network') {
    if (req.method === 'GET') {
      return send(res, 200, buildStatusPayload(deps));
    }
    if (req.method === 'POST') {
      readJson(req, async (err, body) => {
        if (err) {
          sendError(res, 400, 'BAD_REQUEST', err.message);
          return;
        }
        configStore.update(body);
        await reloadNetworkRuntime();
        send(res, 200, buildStatusPayload(deps));
      });
      return true;
    }
    return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use GET or POST.');
  }

  if (url.pathname === '/workspace/network/generate-token') {
    if (req.method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.');
    }
    const token = generateStrongToken();
    configStore.update({ authToken: token });
    return send(res, 200, { ok: true, token });
  }

  if (url.pathname === '/workspace/network/ddns-run') {
    if (req.method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.');
    }
    readJson(req, (err, body) => {
      if (err) {
        sendError(res, 400, 'BAD_REQUEST', err.message);
        return;
      }
      const force = !(body && body.force === false);
      runDdnsOnce(configStore, { force })
        .then((result) => send(res, 200, Object.assign({ ok: true }, result, buildStatusPayload(deps))))
        .catch((runErr) => sendError(res, 400, 'DDNS_ERROR', runErr && runErr.message ? runErr.message : String(runErr)));
    });
    return true;
  }

  if (url.pathname === '/workspace/network/cert-issue') {
    if (req.method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.');
    }
    issueCertificateDns01(configStore)
      .then(async (result) => {
        await reloadNetworkRuntime();
        send(res, 200, Object.assign({ ok: true, info: result.info }, buildStatusPayload(deps)));
      })
      .catch((err) => {
        const msg = err && err.message ? err.message : String(err);
        try {
          configStore.update({
            publicAccess: { certStatus: { lastStatus: '证书签发失败：' + msg } },
          });
        } catch (e) {
          // ignore
        }
        sendError(res, 400, 'ACME_ERROR', msg);
      });
    return true;
  }

  if (url.pathname === '/workspace/network/wan-probe') {
    if (req.method !== 'POST') {
      return sendError(res, 405, 'METHOD_NOT_ALLOWED', 'Use POST.');
    }
    readJson(req, async (err, body) => {
      const cfg = configStore.load();
      const pa = cfg.publicAccess;
      const defaultUrl = pa.domain
        ? (pa.httpsPort === 443 ? 'https://' + pa.domain : 'https://' + pa.domain + ':' + String(pa.httpsPort)) + '/health'
        : '';
      const target = body && typeof body.url === 'string' && body.url.trim() !== ''
        ? body.url.trim() : defaultUrl;
      if (!target) {
        sendError(res, 400, 'NO_DOMAIN', '请先设置公网域名');
        return;
      }
      const probe = await probeHttpsHealth(target);
      send(res, 200, probe);
    });
    return true;
  }

  return false;
}

module.exports = {
  handleNetworkRoutes,
};

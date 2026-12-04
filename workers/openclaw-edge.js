// openclaw-edge —— 固定入口 openclaw.rainbowcrrsys.de5.net
//
// 私有入口：/k?=口令（也兼容 /k?k=口令 与 /?k=口令）
//   → 校验通过种一年 HttpOnly Cookie → 跳到 / → 之后所有请求凭 Cookie 放行
//   → 透传到 OpenClaw 官方 Web 界面（不再弹浏览器 Basic 框、不再返回纯文本）
// 没带 Cookie 的请求一律 404，不暴露入口存在。
//
// 仓库里只有模板：盐 / 摘要 / Cookie 值三个占位符由部署脚本在 runner 里
// 从 Actions Secret 算出后替换。口令明文、摘要、Cookie 值都不进仓库、不出现在页面或 URL。
const SALT = '__OC_SALT__';
const HASH = '__OC_HASH__';   // hex(sha256(SALT + ':' + PASSWORD))
const GATE = '__OC_GATE__';   // hex(sha256('gate:' + SALT + ':' + HASH))
const HOST = 'openclaw.rainbowcrrsys.de5.net';
const COOKIE = 'oc_gate';
const API_STATE = 'https://api.github.com/repos/rainbowcrr-sys/github-console/contents/state/openclaw_services.json?ref=main&t=';
const RAW_STATE = 'https://raw.githubusercontent.com/rainbowcrr-sys/github-console/main/state/openclaw_services.json?v=';
const MIRROR_STATE = 'https://raw.githubusercontent.com/rainbowcrr-sys/github-console-status/main/openclaw_services.json?v=';

let CACHE = { at: 0, data: null };

function notFound() {
  return new Response('Not Found\n', {
    status: 404,
    headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' }
  });
}
function switching() {
  return new Response('OpenClaw 正在切换机器，请 10 秒后刷新\n', {
    status: 503,
    headers: {
      'Content-Type': 'text/plain; charset=utf-8',
      'Refresh': '10', 'Retry-After': '10', 'Cache-Control': 'no-store'
    }
  });
}
function recovering(msg) {
  return new Response('OpenClaw 正在恢复：' + String(msg || '源站未就绪') + '\n', {
    status: 503,
    headers: {
      'Content-Type': 'text/plain; charset=utf-8',
      'Refresh': '10', 'Retry-After': '10', 'Cache-Control': 'no-store'
    }
  });
}

async function hex(bytes) {
  return Array.from(new Uint8Array(bytes))
    .map(function (x) { return x.toString(16).padStart(2, '0'); }).join('');
}
async function digest(s) {
  return hex(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
}
function timingSafeEq(a, b) {
  if (a.length !== b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

// 兼容 /k?=zyr201560（空参数名）与 /k?k=zyr201560 以及 /?k=zyr201560
async function keyOk(u) {
  var cand = [];
  try {
    u.searchParams.forEach(function (v, k) { if (v) cand.push(v); });
  } catch (e) {}
  var mm = (u.search || '').match(/[?&][^=&]*=([^&]*)/g) || [];
  for (var j = 0; j < mm.length; j++) {
    var v = mm[j].slice(mm[j].indexOf('=') + 1);
    if (v) cand.push(v);
  }
  for (var i = 0; i < cand.length; i++) {
    if (timingSafeEq(await digest(SALT + ':' + cand[i]), HASH)) return true;
  }
  return false;
}

async function gateOk(request) {
  var c = request.headers.get('Cookie') || '';
  var m = c.match(/(?:^|;\s*)oc_gate=([a-f0-9]{64})(?:;|$)/i);
  return !!m && timingSafeEq(m[1], GATE);
}

function gatePass() {
  return new Response(null, {
    status: 302,
    headers: {
      'Location': '/',
      'Set-Cookie': COOKIE + '=' + GATE +
        '; Path=/; Max-Age=31536000; HttpOnly; Secure; SameSite=Lax',
      'Cache-Control': 'no-store',
      'Content-Type': 'text/plain; charset=utf-8'
    }
  });
}

async function state() {
  if (CACHE.data && Date.now() - CACHE.at < 5000) return CACHE.data;
  var urls = [API_STATE + Date.now(), RAW_STATE + Date.now(), MIRROR_STATE + Date.now()];
  var rs = await Promise.allSettled(urls.map(async function (u) {
    var r = await fetch(u, {
      cf: { cacheTtl: 0, cacheEverything: false },
      headers: { 'Accept': 'application/vnd.github.raw',
                 'User-Agent': 'openclaw-edge', 'Cache-Control': 'no-cache' }
    });
    if (!r.ok) throw new Error('http ' + r.status);
    var d = await r.json();
    if (!d || typeof d.status !== 'string') throw new Error('bad shape');
    return d;
  }));
  var ok = rs.filter(function (x) { return x.status === 'fulfilled'; })
             .map(function (x) { return x.value; });
  if (ok.length) {
    ok.sort(function (a, b) { return (Number(b.version) || 0) - (Number(a.version) || 0); });
    CACHE = { at: Date.now(), data: ok[0] };
    return ok[0];
  }
  return CACHE.data;
}

async function handle(request) {
  var u0 = new URL(request.url);
  var isKeyPath = (u0.pathname === '/k' || u0.pathname === '/k/');

  // 私有链接：验 k → 种 Cookie → 落到官方界面
  if ((isKeyPath || u0.pathname === '/') && u0.search && await keyOk(u0)) return gatePass();
  if (isKeyPath) return notFound();
  if (!await gateOk(request)) return notFound();

  var s = await state();
  if (!s || s.status !== 'ready' || !s.url) return switching();
  // 守护每 5 分钟写一次心跳。超过 12 分钟没更新，说明旧 VM 已死、
  // 状态是残留，别把流量打到那条已经断掉的隧道。
  var ageMs = Date.now() - Date.parse(s.updated_at || '');
  if (!isFinite(ageMs) || ageMs > 12 * 60 * 1000) {
    return recovering('状态心跳超时，等待新 VM 接管');
  }

  var t;
  try { t = new URL(s.url); } catch (e) { return recovering('状态里的隧道地址异常'); }

  var u = new URL(request.url);
  u.protocol = t.protocol;
  u.host = t.host;
  var h = new Headers(request.headers);
  h.delete('authorization');                 // 边缘不放行任何外部凭据，交给官方界面自己处理
  // 网关要求「代理必须重建客户端归属头」：客户端带的转发头一律剥掉，
  // 只保留 Cloudflare 边缘注入、无法伪造的客户端 IP，再由可信代理重写。
  ['x-forwarded-for', 'x-forwarded-proto', 'x-forwarded-host', 'x-forwarded-port',
   'x-forwarded-scheme', 'x-forwarded-user', 'x-real-ip', 'forwarded',
   'cf-connecting-ip', 'cf-ipcountry', 'cf-ray', 'cf-visitor',
   'tailscale-user-login', 'tailscale-user-name'].forEach(function (n) { h.delete(n); });
  var clientIp = request.headers.get('CF-Connecting-IP') ||
                 (request.cf && request.cf.ip) || '127.0.0.1';
  h.set('X-Forwarded-For', clientIp);
  h.set('X-Forwarded-Proto', 'https');
  h.set('X-Forwarded-Host', u0.host);
  h.set('Host', t.host);                     // 隧道按域名回源
  var init = { method: request.method, headers: h, redirect: 'manual' };
  if (request.method !== 'GET' && request.method !== 'HEAD') init.body = request.body;

  var upgrade = (request.headers.get('Upgrade') || '').toLowerCase();
  try {
    var resp = await fetch(new Request(u, init));
    if (upgrade === 'websocket') {
      if (resp.status === 101 && resp.webSocket) {
        return new Response(null, { status: 101, webSocket: resp.webSocket });
      }
      return recovering('WebSocket 升级被源站拒绝（HTTP ' + resp.status + '）');
    }
    if (resp.status >= 500) return recovering('源站 HTTP ' + resp.status);
    return resp;
  } catch (e) { return recovering(String(e && e.message || e).slice(0, 90)); }
}

addEventListener('fetch', function (e) { e.respondWith(handle(e.request)); });

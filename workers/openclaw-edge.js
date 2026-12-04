// openclaw-edge —— 固定入口 openclaw.rainbowcrrsys.de5.net
//
// 私有入口：/k?=口令（也兼容 /k?k=口令 与 /?k=口令）
//   → 校验通过种一年 HttpOnly Cookie → 直接返回【OpenClaw 原版 Control UI】
//   → 之后所有请求凭 Cookie 放行，原样透传到源站网关，不改一个字节
//
// 没有任何自造页面、没有兜底界面、没有注入脚本、没有跳转，HTML 正文一个字节不改。
// App 内嵌是第三方上下文：Cookie 用 SameSite=None 才会回传；官方页面自身的
// 同源静态资源（/assets/*、favicon、manifest）额外放行，避免不存 Cookie 的
// WebView 把全部 JS/CSS 打成 404 而白屏。HTML 入口与 API/WS 仍严格挡。
// 仓库里只有模板：盐 / 摘要 / Cookie 值三个占位符由部署脚本在 runner 里
// 从 Actions Secret 算出后替换。口令明文、摘要、Cookie 值都不进仓库。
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
    headers: { 'Content-Type': 'text/plain; charset=utf-8',
      'Refresh': '10', 'Retry-After': '10', 'Cache-Control': 'no-store' }
  });
}
function recovering(msg) {
  return new Response('OpenClaw 正在恢复：' + String(msg || '源站未就绪') + '\n', {
    status: 503,
    headers: { 'Content-Type': 'text/plain; charset=utf-8',
      'Refresh': '10', 'Retry-After': '10', 'Cache-Control': 'no-store' }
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
async function keyOk(u) {
  var cand = [];
  try { u.searchParams.forEach(function (v, k) { if (v) cand.push(v); }); } catch (e) {}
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

async function fetchState(urls) {
  if (CACHE.data && Date.now() - CACHE.at < 5000) return CACHE.data;
  var rs = await Promise.allSettled(urls.map(async function (u) {
    var r = await fetch(u, { cf: { cacheTtl: 0, cacheEverything: false },
      headers: { 'Accept': 'application/vnd.github.raw',
                 'User-Agent': 'openclaw-edge', 'Cache-Control': 'no-cache' } });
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
async function state() {
  return fetchState([API_STATE + Date.now(), RAW_STATE + Date.now(), MIRROR_STATE + Date.now()]);
}

// 构造到源站网关的请求（统一去掉边缘侧头，补上真实访客 IP）
function upstream(request, u0, s, path) {
  var t;
  try { t = new URL(s.url); } catch (e) { return null; }
  var u = new URL(request.url);
  u.protocol = t.protocol; u.host = t.host;
  if (path !== undefined) u.pathname = path;
  var h = new Headers(request.headers);
  h.delete('authorization');
  ['x-forwarded-for', 'x-forwarded-proto', 'x-forwarded-host', 'x-forwarded-port',
   'x-forwarded-scheme', 'x-forwarded-user', 'x-real-ip', 'forwarded',
   'cf-connecting-ip', 'cf-ipcountry', 'cf-ray', 'cf-visitor',
   'tailscale-user-login', 'tailscale-user-name'].forEach(function (n) { h.delete(n); });
  var ip = request.headers.get('CF-Connecting-IP') ||
           (request.cf && request.cf.ip) || '127.0.0.1';
  h.set('X-Forwarded-For', ip);
  h.set('X-Forwarded-Proto', 'https');
  h.set('X-Forwarded-Host', u0.host);
  h.set('Host', t.host);
  return new Request(u, {
    method: request.method, headers: h, redirect: 'manual',
    body: (request.method !== 'GET' && request.method !== 'HEAD') ? request.body : undefined
  });
}

function gateHeaders() {
  return {
    // App 内嵌 WebView 属于第三方上下文：SameSite=Lax 不会在页面子资源请求上回传，
    // 导致官方 UI 的全部 JS/CSS 被 gate 挡成 404 → 只剩白屏。None + Secure 才回传。
    'Set-Cookie': COOKIE + '=' + GATE +
      '; Path=/; Max-Age=31536000; HttpOnly; Secure; SameSite=None',
    'Content-Type': 'text/html; charset=utf-8',
    'Cache-Control': 'no-store, no-cache, must-revalidate, max-age=0',
    'Pragma': 'no-cache', 'Expires': '0',
    'X-Content-Type-Options': 'nosniff'
  };
}

// 私有链接：一次请求直接把【原版官方 Control UI】给回来，不改 HTML、不注入、不跳转。
async function gatePass(request, u0) {
  var s = await state();
  if (!s || s.status !== 'ready' || !s.url) return recovering('源站未就绪，请稍后刷新');
  var req = upstream(request, u0, s, '/');
  if (!req) return recovering('状态里的隧道地址异常');
  try {
    var r = await fetch(req);
    if (r.status !== 200) return recovering('源站 HTTP ' + r.status);
    if ((r.headers.get('Content-Type') || '').toLowerCase().indexOf('text/html') < 0) {
      return recovering('源站未返回页面');
    }
    var hh = new Headers(r.headers);
    var extra = gateHeaders();
    Object.keys(extra).forEach(function (k) { hh.set(k, extra[k]); });
    return new Response(r.body, { status: 200, headers: hh });
  } catch (e) { return recovering(String(e && e.message || e).slice(0, 90)); }
}

// 原版 Control UI 自己引用的同源静态资源：/assets/*、favicon、manifest 等。
// 这些只是官方前端代码，不含任何用户数据；放行它们才能让不回传 Cookie 的
// 内嵌 WebView 把原版界面真正渲染出来。HTML 文档入口仍然严格挡。
function isOfficialAsset(path) {
  if (path.indexOf('/assets/') === 0) return true;
  return /\.(js|mjs|css|map|png|svg|ico|webp|jpe?g|gif|woff2?|ttf|webmanifest|json)$/i
    .test(path.split('?')[0]);
}

async function handle(request) {
  var u0 = new URL(request.url);
  var isKeyPath = (u0.pathname === '/k' || u0.pathname === '/k/');

  if ((isKeyPath || u0.pathname === '/') && u0.search && await keyOk(u0)) {
    return await gatePass(request, u0);
  }
  if (isKeyPath) return notFound();

  var s = await state();
  if (!s || s.status !== 'ready' || !s.url) return switching();
  var ageMs = Date.now() - Date.parse(s.updated_at || '');
  if (!isFinite(ageMs) || ageMs > 12 * 60 * 1000) {
    return recovering('状态心跳超时，等待新 VM 接管');
  }

  // HTML 文档 / API / WS 仍必须带门 Cookie；官方静态资源例外。
  if (!isOfficialAsset(u0.pathname) && !await gateOk(request)) return notFound();

  // /full 与根域都落到官方首页；其余路径原样透传（官方 UI 的静态资源、API、WS）。
  var path = (u0.pathname === '/full' || u0.pathname === '/full/') ? '/' : undefined;
  var req = upstream(request, u0, s, path);
  if (!req) return recovering('状态里的隧道地址异常');

  var upgrade = (request.headers.get('Upgrade') || '').toLowerCase();
  try {
    var resp = await fetch(req);
    if (upgrade === 'websocket') {
      if (resp.status === 101 && resp.webSocket) {
        return new Response(null, { status: 101, webSocket: resp.webSocket });
      }
      return recovering('WebSocket 升级被源站拒绝（HTTP ' + resp.status + '）');
    }
    if (resp.status >= 500) return recovering('源站 HTTP ' + resp.status);
    var ct = (resp.headers.get('Content-Type') || '').toLowerCase();
    if (ct.indexOf('text/html') >= 0) {
      // 原版页面：只加一个禁缓存头，正文一个字节都不动
      var hh = new Headers(resp.headers);
      hh.set('Cache-Control', 'no-store');
      return new Response(resp.body, { status: resp.status, headers: hh });
    }
    return resp;
  } catch (e) { return recovering(String(e && e.message || e).slice(0, 90)); }
}

addEventListener('fetch', function (e) { e.respondWith(handle(e.request)); });

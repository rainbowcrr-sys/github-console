// openclaw-edge —— 固定入口 openclaw.rainbowcrrsys.de5.net
//
// 私有入口：/k?=口令（也兼容 /k?k=口令 与 /?k=口令）
//   → 校验通过种一年 HttpOnly Cookie → 直接返回【OpenClaw 原版 Control UI】
//   → 之后所有请求凭 Cookie 放行，原样透传到源站网关
//
// 页面主体仍是一字节不改的官方 HTML。只额外做两件兼容处理：
//  1) Cookie 用 SameSite=None（App 内嵌是第三方上下文才回传），
//     官方页面自身的同源静态资源放行，避免子资源被门挡成 404。
//  2) 注入一段极小的 classic 巡检脚本：若 2.5 秒后官方 UI 的 DOM 仍未挂载
//     （部分腾讯 X5 / 老 WebView 不执行 type="module"，HTML 壳出来但全白），
//     就加载 /assets/openclaw-legacy.js —— 那是把【同一份官方前端源码】
//     用 esbuild 重打成的 classic IIFE，不是自造页面、不是替身界面。
//     现代浏览器正常渲染时这段脚本什么也不加载。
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

// 真因（截图实证）：官方两个内联脚本里有一段 mount recovery —— 只要
// type="module" 没挂载，就按 1/2/4/8s 反复 location.reload() 重试。
// 于是默认展开的启动失败面板「闪一下就没了」，外链 guard 的定时器也
// 每次被重置、永远加载不到兼容包。所以这里直接移除官方内联脚本与 ESM
// 入口，界面改由【同一份官方源码】重打成的 classic bundle 挂载。
// CSP 仍是 script-src 'self'（允许同源外链），guard 必须外链、不能内联；
// 同时去掉会拒绝 App 内嵌容器的 X-Frame-Options / frame-ancestors 'none'。
const LEGACY_GUARD = '<script data-cfasync="false" src="/assets/openclaw-guard.js"><\/script>';

// 官方 HTML 里 openclaw-mount-fallback 默认带 hidden。这里默认展开它作为
// 「正在加载」提示（仍是官方原版自带 DOM/CSS，不是自造页面），classic
// bundle 挂载成功后由 guard 收起。
const DIAG_TAG = '2026-12-04-noscript-ok';
const NOSCRIPT = '<noscript>' +
  '<div style="max-width:680px;margin:32px auto;padding:16px 20px;' +
  'border:1px solid #d1d9e0;border-radius:8px;background:#fff;color:#24292f;' +
  'font:15px/1.6 -apple-system,BlinkMacSystemFont,Segoe UI,sans-serif">' +
  '<strong>OpenClaw Control UI</strong><br>' +
  '页面已送达，但当前环境未启用 JavaScript，控制台界面无法挂载。<br>' +
  '<span style="color:#57606a;font-size:12px">诊断标记 ' + DIAG_TAG + '</span>' +
  '</div><\/noscript>';

function revealFallback(html) {
  html = html.replace(
    /(<section\b[^>]*\bid="openclaw-mount-fallback"[^>]*?)\s+hidden\b/i,
    '$1'
  );
  html = html.replace(/<body\b([^>]*)>/i, function (m, attrs) {
    if (/\bclass\s*=/i.test(attrs)) {
      return m.replace(/\bclass\s*=\s*"([^"]*)"/i,
        'class="$1 openclaw-mount-fallback-active"');
    }
    return '<body' + attrs + ' class="openclaw-mount-fallback-active">';
  });
  return html;
}

function stripOfficialScripts(html) {
  // 1) 所有不带 src 的内联 <script>：主题初始化 + mount recovery。
  html = html.replace(/<script\b(?![^>]*\bsrc\s*=)[^>]*>[\s\S]*?<\/script>/gi, '');
  // 2) 官方 ESM 入口（带 type="module" 的外链脚本）。
  html = html.replace(/<script\b[^>]*\btype\s*=\s*["']module["'][^>]*>\s*<\/script>/gi, '');
  return html;
}

function injectGuard(html) {
  html = stripOfficialScripts(html);
  html = revealFallback(html);
  // noscript 放在 body 开头：JS 启用时完全不渲染
  html = html.replace(/<body\b[^>]*>/i, function (m) { return m + NOSCRIPT; });
  // guard 必须放在 body 末尾：立即执行时 DOM 元素已全部存在
  var j = html.lastIndexOf('</body>');
  if (j >= 0) return html.slice(0, j) + LEGACY_GUARD + html.slice(j);
  return html + LEGACY_GUARD;
}
function relaxHeaders(hh) {
  hh.delete('x-frame-options');
  var csp = hh.get('content-security-policy');
  if (csp) {
    hh.set('content-security-policy',
      csp.replace(/frame-ancestors\s+'none'\s*;?/gi, '').replace(/\s{2,}/g, ' ').trim());
  }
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

// 主站（nginx + PHP）隧道：页面渲染用它，网关隧道只给 /full 与官方静态资源。
var SITE_CACHE = { at: 0, data: null };
async function siteState() {
  if (SITE_CACHE.data && Date.now() - SITE_CACHE.at < 5000) return SITE_CACHE.data;
  var repo = 'rainbowcrr-sys/github-console';
  var t = Date.now();
  var urls = [
    'https://api.github.com/repos/' + repo + '/contents/state/services.json?ref=main&t=' + t,
    'https://raw.githubusercontent.com/' + repo + '/main/state/services.json?v=' + t,
    'https://raw.githubusercontent.com/' + repo + '-status/main/services.json?v=' + t,
  ];
  var rs = await Promise.allSettled(urls.map(async function (u) {
    var r = await fetch(u, { cf: { cacheTtl: 0, cacheEverything: false },
      headers: { 'User-Agent': 'openclaw-edge', 'Cache-Control': 'no-cache' } });
    if (!r.ok) throw new Error('http ' + r.status);
    var d = await r.json();
    if (!d || typeof d.site !== 'string') throw new Error('bad shape');
    return d;
  }));
  var ok = rs.filter(function (x) { return x.status === 'fulfilled'; })
             .map(function (x) { return x.value; });
  if (ok.length) {
    ok.sort(function (a, b) { return (Number(b.version) || 0) - (Number(a.version) || 0); });
    SITE_CACHE = { at: Date.now(), data: ok[0] };
    return ok[0];
  }
  return SITE_CACHE.data;
}

async function upstream(request, u0, s, path) {
  var t;
  // openclaw_services.json 用 url（网关 :18789）；services.json 用 site（nginx :80）。
  // oc-static.php 在 nginx 上，页面请求必须走 site 隧道，否则会被网关吐回 SPA。
  try { t = new URL(s.url || s.site || ''); } catch (e) { return null; }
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
  // 表单 POST：必须读成字符串再构造 Request。直接传 request.body（流）会触发
  // "duplex option is required" 抛错，聊天表单会被误报成「正在恢复」503。
  var body = undefined;
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    try { body = await request.text(); } catch (e) { body = undefined; }
  }
  return new Request(u, {
    method: request.method, headers: h, redirect: 'manual', body: body
  });
}

function gateHeaders() {
  return {
    'Set-Cookie': COOKIE + '=' + GATE +
      '; Path=/; Max-Age=31536000; HttpOnly; Secure; SameSite=None',
    'Content-Type': 'text/html; charset=utf-8',
    'Cache-Control': 'no-store, no-cache, must-revalidate, max-age=0',
    'Pragma': 'no-cache', 'Expires': '0',
    'X-Content-Type-Options': 'nosniff'
  };
}

// 零 JS、零外链：主文档一个响应就是完整界面。内嵌 WebView 不加载子资源、
// 不执行脚本时，官方 SPA 永远停在 "Control UI did not start"。这里把入口
// 回源到 VM 上的 oc-static.php（服务端渲染 + 表单聊天），物理上必定可见。
// 真·原版 SPA 仍保留在 /full，能跑现代浏览器的设备手输即可。
const STATIC_PATH = '/oc-static.php';
const GATE_HEADER = 'rainbowcrr-oc-static-v1';

async function gatePass(request, u0) {
  var s = await siteState();
  if (!s || !s.site) return recovering('网站服务未就绪，请稍后刷新');
  var req = await upstream(request, u0, s, STATIC_PATH);
  if (!req) return recovering('状态里的隧道地址异常');
  req.headers.set('X-OC-Gate', GATE_HEADER);
  try {
    var r = await fetch(req);
    if (r.status !== 200) return recovering('源站 HTTP ' + r.status);
    if ((r.headers.get('Content-Type') || '').toLowerCase().indexOf('text/html') < 0) {
      return recovering('源站未返回页面');
    }
    var html = await r.text();
    var hh = new Headers(r.headers);
    hh.delete('content-length'); hh.delete('content-encoding');
    relaxHeaders(hh);
    hh.set('Content-Security-Policy',
      "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; " +
      "form-action 'self'; base-uri 'none'; object-src 'none'");
    var extra = gateHeaders();
    Object.keys(extra).forEach(function (k) { hh.set(k, extra[k]); });
    return new Response(html, { status: 200, headers: hh });
  } catch (e) { return recovering(String(e && e.message || e).slice(0, 90)); }
}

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

  var isFull = (u0.pathname === '/full' || u0.pathname === '/full/');
  var isAsset = isOfficialAsset(u0.pathname);
  if (!isAsset && !isFull && !await gateOk(request) && !await keyOk(u0)) return notFound();

  // /full = 真·原版 SPA（原样透传，不注入）；其余页面 = 零 JS 服务端渲染版。
  // 页面回源到 nginx(:80)，官方资源与 /full 回源到网关(:18789)。
  var path = isFull ? '/' : (isAsset ? undefined : STATIC_PATH);
  var target = (isFull || isAsset) ? s : await siteState();
  if (!target) return recovering('网站服务状态不可用');
  var req = await upstream(request, u0, target, path);
  if (!req) return recovering('状态里的隧道地址异常');
  if (!isFull && !isAsset) req.headers.set('X-OC-Gate', GATE_HEADER);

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
      var hh = new Headers(resp.headers);
      hh.delete('content-length'); hh.delete('content-encoding');
      relaxHeaders(hh);
      hh.set('Cache-Control', 'no-store');
      if (isFull) {
        // 真·原版，一个字节不改
        return new Response(resp.body, { status: resp.status, headers: hh });
      }
      hh.set('Content-Security-Policy',
        "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; " +
        "form-action 'self'; base-uri 'none'; object-src 'none'");
      return new Response(await resp.text(), { status: resp.status, headers: hh });
    }
    // module 脚本默认走 CORS 模式：补一个同源许可，避免 X5 内核静默拦掉
    if (isOfficialAsset(u0.pathname) && /\.(js|mjs|css)$/i.test(u0.pathname.split('?')[0])) {
      var ah = new Headers(resp.headers);
      ah.set('Access-Control-Allow-Origin', '*');
      return new Response(resp.body, { status: resp.status, headers: ah });
    }
    return resp;
  } catch (e) { return recovering(String(e && e.message || e).slice(0, 90)); }
}

addEventListener('fetch', function (e) { e.respondWith(handle(e.request)); });

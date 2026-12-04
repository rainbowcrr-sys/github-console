// openclaw-edge —— 固定入口 openclaw.rainbowcrrsys.de5.net
//
// 私有入口：/k?=口令（也兼容 /k?k=口令 与 /?k=口令）
//   → 校验通过种一年 HttpOnly Cookie → 跳到 / → 之后所有请求凭 Cookie 放行
//
// 宿主锁在 2026.9.37：它的 Control UI 没有「请更新浏览器」门槛，
// 但受限 WebView 仍跑不动它的 ES modules / importmap，会白屏。
// 所以默认入口（/k 与 /）一次请求直出自包含纯 ES5 界面：零 module、
// 零外部资源、零跳转、零 DOM 判断，拿到就一定能看见。
// 官方完整界面只保留在 /full，供内核够新的设备手动进入，失败再退 /c。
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
const SITE_API = 'https://api.github.com/repos/rainbowcrr-sys/github-console/contents/state/services.json?ref=main&t=';
const SITE_RAW = 'https://raw.githubusercontent.com/rainbowcrr-sys/github-console/main/state/services.json?v=';

let CACHE = { at: 0, data: null };
let SITE_CACHE = { at: 0, data: null };

// ---------------------------------------------------------------- 兼容界面
const COMPAT_HTML = '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">' +
'<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">' +
'<title>OpenClaw · 兼容模式</title><style>' +
'*{box-sizing:border-box}body{margin:0;background:#f6f8fa;color:#24292f;font:15px/1.65 -apple-system,BlinkMacSystemFont,"Segoe UI","Microsoft YaHei","PingFang SC",sans-serif}' +
'.hd{position:sticky;top:0;z-index:2;background:#fff;border-bottom:1px solid #d1d9e0;padding:10px 14px;display:flex;align-items:center;gap:10px;flex-wrap:wrap}' +
'.hd b{font-size:16px}.hd .sp{flex:1}.hd .m{color:#59636e;font-size:12px}' +
'.btn{border:1px solid #d1d9e0;background:#f6f8fa;color:#24292f;border-radius:6px;padding:6px 11px;font-size:13px;cursor:pointer;min-height:36px}' +
'.btn.pri{background:#0969da;color:#fff;border-color:#0969da}' +
'#log{max-width:820px;margin:0 auto;padding:16px 14px 120px}' +
'.row{margin:0 0 14px;display:flex;gap:9px}.who{flex:0 0 34px;height:34px;border-radius:6px;display:flex;align-items:center;justify-content:center;font-weight:600;font-size:13px;background:#d1d9e0;color:#24292f}' +
'.u .who{background:#0969da;color:#fff}.txt{flex:1;min-width:0;background:#fff;border:1px solid #d1d9e0;border-radius:8px;padding:9px 12px;white-space:pre-wrap;word-break:break-word}' +
'.u .txt{background:#ddf4ff;border-color:#b6e3ff}.meta{color:#59636e;font-size:11px;margin-top:5px}' +
'.ft{position:fixed;left:0;right:0;bottom:0;background:#fff;border-top:1px solid #d1d9e0;padding:10px 14px}' +
'.ft .in{max-width:820px;margin:0 auto;display:flex;gap:8px;align-items:flex-end}' +
'#q{flex:1;min-height:44px;max-height:130px;resize:vertical;border:1px solid #d1d9e0;border-radius:6px;padding:10px;font:16px/1.5 inherit;outline:none}' +
'#q:focus{border-color:#0969da}.note{max-width:820px;margin:0 auto;color:#59636e;font-size:12px;padding:0 14px 6px}' +
'@media (prefers-color-scheme:dark){body{background:#0d1117;color:#e6edf3}.hd,.ft{background:#161b22;border-color:#3d444d}.txt,.btn{background:#21262d;border-color:#3d444d;color:#e6edf3}.u .txt{background:#0c2d6b;border-color:#1f6feb}.who{background:#30363d;color:#e6edf3}#q{background:#0d1117;color:#e6edf3;border-color:#3d444d}}' +
'</style></head><body>' +
'<div class="hd"><b>OpenClaw</b><span class="m">兼容模式 · qwen3:8b</span><span class="sp"></span>' +
'<span class="m" id="cnt">0 条</span><button class="btn" onclick="clr()">清空</button></div>' +
'<div id="log"><div class="row a"><div class="who">AI</div><div class="txt">界面已就绪。直接在下面输入消息即可；历史记录载入后会自动显示在这里。</div></div></div>' +
'<div class="note" id="st">界面已就绪 · 正在读取历史…</div>' +
'<div class="ft"><div class="in"><textarea id="q" rows="1" placeholder="说点什么…"></textarea>' +
'<button class="btn pri" id="go" onclick="send()">发送</button></div></div>' +
'<script>' +
'function esc(s){var d=document.createElement("div");d.appendChild(document.createTextNode(String(s)));return d.innerHTML}' +
'function paint(a){var L=document.getElementById("log"),h="";for(var i=0;i<a.length;i++){var m=a[i],u=m.role==="user";' +
'h+="<div class=\\"row "+(u?"u":"a")+"\\"><div class=\\"who\\">"+(u?"我":"AI")+"</div><div class=\\"txt\\">"+esc(m.content)+"</div></div>"}' +
'L.innerHTML=h;document.getElementById("cnt").textContent=a.length+" 条";window.scrollTo(0,document.body.scrollHeight)}' +
'function xhr(method,url,body,cb){var x=new XMLHttpRequest();x.open(method,url,true);x.timeout=600000;' +
'if(body)x.setRequestHeader("Content-Type","application/json");' +
'x.onreadystatechange=function(){if(x.readyState===4){var d={};try{d=JSON.parse(x.responseText)}catch(e){}cb(x.status,d)}};' +
'x.onerror=function(){cb(0,{})};x.ontimeout=function(){cb(0,{error:"超时"})};x.send(body||null)}' +
'function load(){xhr("GET","/oc/history?t="+Date.now(),null,function(s,d){paint(d.messages||[]);document.getElementById("st").textContent="历史在服务器，换机器也在"})}' +
'function clr(){if(!confirm("清空全部聊天记录？"))return;xhr("POST","/oc/clear?t="+Date.now(),"{}",function(){load()})}' +
'function send(){var q=document.getElementById("q"),v=q.value.replace(/^\\s+|\\s+$/g,"");if(!v)return;' +
'q.value="";var g=document.getElementById("go");g.disabled=true;document.getElementById("st").textContent="正在生成…首次可能要几分钟，别关页面";' +
'var L=document.getElementById("log");L.innerHTML+="<div class=\\"row u\\"><div class=\\"who\\">我</div><div class=\\"txt\\">"+esc(v)+"</div></div>";window.scrollTo(0,document.body.scrollHeight);' +
'xhr("POST","/oc/chat?t="+Date.now(),JSON.stringify({message:v}),function(s,d){g.disabled=false;' +
'if(d.ok){document.getElementById("st").textContent="完成";load()}else{document.getElementById("st").textContent="失败："+(d.error||("HTTP "+s));' +
'L.innerHTML+="<div class=\\"row a\\"><div class=\\"who\\">AI</div><div class=\\"txt\\">"+esc(d.detail||d.error||"没拿到回复")+"</div></div>"}})}' +
'document.getElementById("q").addEventListener("keydown",function(e){if(e.key==="Enter"&&!e.shiftKey){e.preventDefault();send()}});' +
'load();' +
'<\/script></body></html>';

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
async function gatePass(request, u0) {
  // 受限 WebView 里官方 Control UI 的 module 脚本不执行，页面就是全白；
  // 内联 shim 也可能被 CSP 拦掉，靠「等几秒再跳」不可靠。
  // 所以私有链接一次请求直接返回自包含纯 ES5 界面：无 module、无 importmap、
  // 无外部资源、无跳转、无 DOM 判断，拿到就一定能看见。
  return new Response(COMPAT_HTML, {
    status: 200,
    headers: {
      'Set-Cookie': COOKIE + '=' + GATE +
        '; Path=/; Max-Age=31536000; HttpOnly; Secure; SameSite=Lax',
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store, no-cache, must-revalidate, max-age=0',
      'Pragma': 'no-cache', 'Expires': '0',
      'X-Content-Type-Options': 'nosniff'
    }
  });
}
function compat() {
  return new Response(COMPAT_HTML, {
    headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' }
  });
}

async function fetchState(urls, cache) {
  if (cache.data && Date.now() - cache.at < 5000) return cache.data;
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
    cache = { at: Date.now(), data: ok[0] };
    return cache.data;
  }
  return cache.data;
}
async function state() {
  var d = await fetchState([API_STATE + Date.now(), RAW_STATE + Date.now(), MIRROR_STATE + Date.now()], CACHE);
  if (d) CACHE = { at: Date.now(), data: d };
  return d;
}
async function siteState() {
  var d = await fetchState([SITE_API + Date.now(), SITE_RAW + Date.now()], SITE_CACHE);
  if (d) SITE_CACHE = { at: Date.now(), data: d };
  return d;
}

// 官方 UI 判「浏览器不支持」时会派发这个事件；抢在它渲染提示页之前跳兼容界面。
const FALLBACK_SHIM = '<script>(function(){' +
  'var done=false;function jump(){if(done)return;done=true;' +
  'if(location.pathname!=="/c"&&location.pathname!=="/c/")location.replace("/c?from=ui")}' +
  'window.addEventListener("openclaw-control-ui-unsupported-browser",jump,{once:true});' +
  'window.addEventListener("openclaw-control-ui-rendered",function(){done=true},{once:true});' +
  'function ready(){var r=document.getElementById("root")||document.getElementById("app");' +
  'if(r)return (r.children.length>0||(r.innerHTML||"").length>200);' +
  'var b=document.body;if(!b)return false;' +
  'return b.querySelectorAll("div,header,main,section,button,input,table,nav").length>2}' +
  'setTimeout(function(){if(done)return;if(ready()){done=true;return}' +
  'setTimeout(function(){if(!done&&!ready())jump();else done=true},3500)},2500);' +
  '})();<\/script>';

function injectShim(text) {
  var i = text.indexOf('<head>');
  if (i < 0) return text;
  return text.slice(0, i + 6) + FALLBACK_SHIM + text.slice(i + 6);
}

// 保留：取源站官方 Control UI 并注入兜底 shim（当前仅 /full 路径走源站透传）。
// 默认入口不再依赖它，因此它是否可用都不影响「打开就能看见」。
async function officialHtml(request, u0) {
  var s = await state();
  if (!s || s.status !== 'ready' || !s.url) return null;
  var t;
  try { t = new URL(s.url); } catch (e) { return null; }
  var u = new URL(request.url);
  u.protocol = t.protocol; u.host = t.host; u.pathname = '/';
  var h = new Headers(request.headers);
  h.delete('authorization');
  ['x-forwarded-for','x-forwarded-proto','x-forwarded-host','x-forwarded-port',
   'x-forwarded-scheme','x-forwarded-user','x-real-ip','forwarded',
   'cf-connecting-ip','cf-ipcountry','cf-ray','cf-visitor',
   'tailscale-user-login','tailscale-user-name'].forEach(function(n){h.delete(n)});
  var ip = request.headers.get('CF-Connecting-IP') ||
           (request.cf && request.cf.ip) || '127.0.0.1';
  h.set('X-Forwarded-For', ip);
  h.set('X-Forwarded-Proto', 'https');
  h.set('X-Forwarded-Host', u0.host);
  h.set('Host', t.host);
  try {
    var r = await fetch(new Request(u, { method: 'GET', headers: h, redirect: 'manual' }));
    if (r.status !== 200) return null;
    if ((r.headers.get('Content-Type') || '').toLowerCase().indexOf('text/html') < 0) return null;
    return injectShim(await r.text());
  } catch (e) { return null; }
}

async function handle(request) {
  var u0 = new URL(request.url);
  var isKeyPath = (u0.pathname === '/k' || u0.pathname === '/k/');

  if ((isKeyPath || u0.pathname === '/') && u0.search && await keyOk(u0)) return await gatePass(request, u0);
  if (isKeyPath) return notFound();
  if (!await gateOk(request)) return notFound();
  // 默认一律给自包含界面：私有链接、刷新根域、/c 都是同一个可见界面。
  // 官方完整界面只在 /full 保留，供浏览器内核够新的设备手动进入。
  if (u0.pathname === '/' || u0.pathname === '/c' || u0.pathname === '/c/') return compat();

  // /oc/* 走主站隧道（nginx 80 → PHP 桥），不经过 OpenClaw 网关
  if (u0.pathname.indexOf('/oc/') === 0) {
    var ss = await siteState();
    if (!ss || ss.status !== 'ready' || !ss.site) return switching();
    var st;
    try { st = new URL(ss.site); } catch (e) { return recovering('主站隧道异常'); }
    var su = new URL(request.url);
    su.protocol = st.protocol; su.host = st.host;
    // 直接落到真实 .php 文件：nginx 的 location ~ \.php$ 一定接得住，
    // 不再依赖前端控制器路由或精确 location 的优先级。
    var act = (u0.pathname.split('/')[2] || 'history').split('?')[0];
    su.pathname = '/oc-bridge.php';
    su.search = '?act=' + encodeURIComponent(act) + '&t=' + Date.now();
    var sh = new Headers(request.headers);
    sh.delete('authorization'); sh.delete('cookie');
    sh.set('Host', st.host);
    sh.set('X-Forwarded-Proto', 'https');
    sh.set('X-Forwarded-Host', u0.host);
    var sinit = { method: request.method, headers: sh, redirect: 'manual' };
    if (request.method !== 'GET' && request.method !== 'HEAD') sinit.body = request.body;
    try {
      var sresp = await fetch(new Request(su, sinit));
      return new Response(sresp.body, {
        status: sresp.status, headers: sresp.headers
      });
    } catch (e) { return recovering('桥接不可达：' + String(e && e.message || e).slice(0, 80)); }
  }

  var s = await state();
  if (!s || s.status !== 'ready' || !s.url) return switching();
  var ageMs = Date.now() - Date.parse(s.updated_at || '');
  if (!isFinite(ageMs) || ageMs > 12 * 60 * 1000) {
    return recovering('状态心跳超时，等待新 VM 接管');
  }

  var t;
  try { t = new URL(s.url); } catch (e) { return recovering('状态里的隧道地址异常'); }
  var u = new URL(request.url);
  u.protocol = t.protocol; u.host = t.host;
  if (u0.pathname === '/full' || u0.pathname === '/full/') u.pathname = '/';
  var h = new Headers(request.headers);
  h.delete('authorization');
  ['x-forwarded-for', 'x-forwarded-proto', 'x-forwarded-host', 'x-forwarded-port',
   'x-forwarded-scheme', 'x-forwarded-user', 'x-real-ip', 'forwarded',
   'cf-connecting-ip', 'cf-ipcountry', 'cf-ray', 'cf-visitor',
   'tailscale-user-login', 'tailscale-user-name'].forEach(function (n) { h.delete(n); });
  var clientIp = request.headers.get('CF-Connecting-IP') ||
                 (request.cf && request.cf.ip) || '127.0.0.1';
  h.set('X-Forwarded-For', clientIp);
  h.set('X-Forwarded-Proto', 'https');
  h.set('X-Forwarded-Host', u0.host);
  h.set('Host', t.host);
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
    var ct = (resp.headers.get('Content-Type') || '').toLowerCase();
    if (ct.indexOf('text/html') >= 0 &&
        (u0.pathname === '/' || u0.pathname === '/full' || u0.pathname === '/full/' || u0.pathname === '/index.html')) {
      var body = await resp.text();
      var hh = new Headers(resp.headers);
      hh.set('Cache-Control', 'no-store');
      return new Response(injectShim(body), { status: resp.status, headers: hh });
    }
    return resp;
  } catch (e) { return recovering(String(e && e.message || e).slice(0, 90)); }
}

addEventListener('fetch', function (e) { e.respondWith(handle(e.request)); });

// bil-edge —— 私有转发入口，只服务 bil.rainbowcrrsys.de5.net
// 整页反代 www.bilibili.com 的桌面版真实页面（不是 iframe、不是截图、不是仿站）。
//
// 为什么回源 VM：直连 B 站时 Cloudflare 出口 IP 会被回 412 风控页；
// VM 出口能拿到正常的 302 /zh-Hans 与真实首页，所以 Worker 借主站隧道回源到
// VM 上的 /__bil__/ 反代（nginx 把该前缀剥掉后转发到本机 8089）。
// 不在主站任何页面写出该地址；主站源码里零引用。
//
// 可选口令：把 KEY 改成非空字符串，访问就必须带 ?k=<KEY>；留空 = 打开即看。
const KEY = '';

const SELF = 'https://bil.rainbowcrrsys.de5.net';
const HOST = 'bil.rainbowcrrsys.de5.net';
const PREFIX = '/__bil__';
const DESKTOP_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

const STATE_URLS = [
  'https://api.github.com/repos/rainbowcrr-sys/github-console-status/contents/services.json?ref=main&t=',
  'https://raw.githubusercontent.com/rainbowcrr-sys/github-console-status/main/services.json?v=',
  'https://raw.githubusercontent.com/rainbowcrr-sys/github-console/main/state/services.json?v='
];
let CACHE = { at: 0, data: null };

async function tunnel() {
  if (CACHE.data && Date.now() - CACHE.at < 8000) return CACHE.data;
  const rs = await Promise.allSettled(STATE_URLS.map(async (u) => {
    const r = await fetch(u + Date.now(), {
      cf: { cacheTtl: 0, cacheEverything: false },
      headers: { 'Accept': 'application/vnd.github.raw',
                 'User-Agent': 'bil-edge', 'Cache-Control': 'no-cache' }
    });
    if (!r.ok) throw new Error('http ' + r.status);
    const d = await r.json();
    if (!d || typeof d.site !== 'string') throw new Error('bad shape');
    return d;
  }));
  const ok = rs.filter(x => x.status === 'fulfilled').map(x => x.value);
  if (ok.length) {
    ok.sort((a, b) => (Number(b.version) || 0) - (Number(a.version) || 0));
    CACHE = { at: Date.now(), data: ok[0] };
    return ok[0];
  }
  return CACHE.data;
}

function denied() {
  return new Response('Not found', { status: 404,
    headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
}
function busy(msg) {
  return new Response(msg || '上游暂时不可用，请稍后刷新', { status: 502,
    headers: { 'Content-Type': 'text/plain; charset=utf-8',
               'Refresh': '8', 'Cache-Control': 'no-store' } });
}

function cleanHeaders(src) {
  const h = new Headers();
  const drop = new Set([
    'content-security-policy', 'content-security-policy-report-only',
    'x-frame-options', 'strict-transport-security',
    'content-encoding', 'content-length', 'transfer-encoding',
    'set-cookie', 'alt-svc'
  ]);
  src.forEach((v, k) => { if (!drop.has(k.toLowerCase())) h.set(k, v); });
  return h;
}

// HTML 里指回 B 站主域的绝对链接改回本域，避免一点就跳出隐藏入口。
// 资源 CDN（*.hdslb.com 等）保持原样直连，浏览器可正常加载。
// 相对链接（/video/... 等）天然由 Worker 补前缀，不需要改。
function rewriteHtml(t) {
  return t
    .replace(/https:\/\/www\.bilibili\.com/g, SELF)
    .replace(/http:\/\/www\.bilibili\.com/g, SELF)
    .replace(/\/\/www\.bilibili\.com/g, '//' + HOST)
    .replace(/https:\/\/bilibili\.com/g, SELF)
    .replace(/http:\/\/bilibili\.com/g, SELF)
    .replace(/\/\/bilibili\.com/g, '//' + HOST);
}

function upstreamHeaders(tunnelHost) {
  const h = new Headers();
  h.set('Host', tunnelHost);            // 隧道按域名回源，不能被改成自定义 Host
  h.set('User-Agent', DESKTOP_UA);
  h.set('Accept', 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8');
  h.set('Accept-Language', 'zh-CN,zh;q=0.9,en;q=0.8');
  h.set('Upgrade-Insecure-Requests', '1');
  h.set('X-Forwarded-Host', HOST);
  h.set('X-Forwarded-Proto', 'https');
  h.set('X-Bil-Proxy', '1');
  h.set('Cache-Control', 'no-cache');
  return h;
}

// 把 B 站的 3xx Location 变成「仍然带 /__bil__ 前缀」的下一跳 URL，
// 在 Worker 内部跟随，浏览器地址栏始终是私有子域。
function nextHop(loc, tunnelHost) {
  if (!loc) return null;
  let p;
  if (loc.startsWith('/')) p = loc;
  else if (loc.startsWith('https://www.bilibili.com')) p = loc.slice('https://www.bilibili.com'.length);
  else if (loc.startsWith('http://www.bilibili.com')) p = loc.slice('http://www.bilibili.com'.length);
  else if (loc.startsWith('//www.bilibili.com')) p = loc.slice('//www.bilibili.com'.length);
  else if (loc.startsWith('https://bilibili.com')) p = loc.slice('https://bilibili.com'.length);
  else return null;
  if (p.startsWith(PREFIX)) p = p.slice(PREFIX.length) || '/';
  if (!p.startsWith('/')) p = '/' + p;
  return 'https://' + tunnelHost + PREFIX + p;
}

async function handle(request) {
  const u = new URL(request.url);
  if (KEY && u.searchParams.get('k') !== KEY) return denied();

  const s = await tunnel();
  if (!s || !s.site) return busy('服务正在恢复，请稍后刷新');
  const t = new URL(s.site);

  const h = upstreamHeaders(t.host);
  const init = {
    method: request.method, headers: h, redirect: 'manual',
    cf: { cacheTtl: 0, cacheEverything: false }
  };
  if (request.method !== 'GET' && request.method !== 'HEAD') init.body = request.body;

  // B 站对 VM 出口请求 "/" 回 302 且反代链路易触发 412 风控；
  // "/zh-Hans" 是 B 站自己的简体中文首页，实测直出 200 真实页面。
  const p0 = u.pathname || '/';
  const p = p0 === '/' ? '/zh-Hans' : p0;
  let url = 'https://' + t.host + PREFIX + p + (u.search || '');
  let resp = null;
  const seen = new Set();
  let looped = false;
  // 内部跟随最多 6 跳（B 站首页会 302 到 /zh-Hans），重复 URL 立即停
  for (let i = 0; i < 6; i++) {
    if (seen.has(url)) { looped = true; break; }
    seen.add(url);
    try { resp = await fetch(new Request(url, init)); }
    catch (e) { return busy('上游暂时不可用，请稍后刷新'); }
    if (resp.status >= 300 && resp.status < 400) {
      const nxt = nextHop(resp.headers.get('location'), t.host);
      try { await resp.arrayBuffer(); } catch (e) {}
      if (!nxt || nxt === url) break;
      url = nxt;
      continue;
    }
    break;
  }
  if (!resp) return busy();
  if (looped) return busy('上游重定向循环，请稍后刷新');

  // 仍然 3xx（跳到站外等）：改写 Location 到本域，别把隐藏入口露出去
  if (resp.status >= 300 && resp.status < 400) {
    const loc = resp.headers.get('location') || '';
    const rh = new Headers({ 'Cache-Control': 'no-store' });
    if (loc.startsWith('/')) rh.set('Location', loc);
    else rh.set('Location', SELF + '/');
    return new Response(null, { status: resp.status, headers: rh });
  }

  const out = cleanHeaders(resp.headers);
  out.set('Cache-Control', 'no-store');
  const ct = (resp.headers.get('content-type') || '').toLowerCase();
  if (ct.includes('text/html')) {
    let txt = await resp.text();
    txt = rewriteHtml(txt);
    out.set('Content-Type', 'text/html; charset=utf-8');
    return new Response(txt, { status: resp.status, headers: out });
  }
  return new Response(resp.body, { status: resp.status, headers: out });
}

addEventListener('fetch', e => e.respondWith(handle(e.request)));

// bil-edge —— 私有转发入口，只服务 bil.rainbowcrrsys.de5.net
// 回源 VM 上的 PHP 网关（libcurl 与直连 curl 同 TLS 栈，避开 412 风控）。
// 登录态：浏览器只持有一个 sid，真实 B 站 Cookie 由网关存盘并随快照同步。
// 不在主站任何页面写出该地址；主站源码里零引用。
const KEY = '';                       // 非空则必须带 ?k=<KEY> 才放行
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

// 只剥会破坏「在别的域名下正常显示」的头；Set-Cookie 必须放行（网关种的 sid）。
function cleanHeaders(src) {
  const h = new Headers();
  const drop = new Set([
    'content-security-policy', 'content-security-policy-report-only',
    'x-frame-options', 'strict-transport-security',
    'content-encoding', 'content-length', 'transfer-encoding', 'alt-svc'
  ]);
  src.forEach((v, k) => { if (!drop.has(k.toLowerCase())) h.set(k, v); });
  return h;
}

function upstreamHeaders(tunnelHost, incoming) {
  const h = new Headers();
  h.set('Host', tunnelHost);
  h.set('User-Agent', DESKTOP_UA);
  h.set('Accept', 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8');
  h.set('Accept-Language', 'zh-CN,zh;q=0.9,en;q=0.8');
  h.set('Upgrade-Insecure-Requests', '1');
  h.set('X-Forwarded-Host', HOST);
  h.set('X-Forwarded-Proto', 'https');
  h.set('X-Bil-Proxy', '1');
  h.set('Cache-Control', 'no-cache');
  // 只透传会话 sid，绝不把私有域的其它 Cookie 带给上游
  const ck = incoming.headers.get('cookie') || '';
  const m = /(?:^|;\s*)rb_bil_sid=([a-f0-9]{32})/.exec(ck);
  if (m) h.set('Cookie', 'rb_bil_sid=' + m[1]);
  return h;
}

// 把上游 Location 变成仍带 /__bil__ 前缀的下一跳，全程留在私有子域
function nextHop(loc, tunnelHost) {
  if (!loc) return null;
  let p = null;
  if (loc.startsWith(SELF)) p = loc.slice(SELF.length) || '/';
  else if (loc.startsWith('/')) p = loc;
  else if (/^https?:\/\/[a-z0-9.-]*\.bilibili\.com/i.test(loc))
    p = loc.replace(/^https?:\/\/[a-z0-9.-]*\.bilibili\.com/i, '') || '/';
  if (!p) return null;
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
  const h = upstreamHeaders(t.host, request);

  const init = {
    method: request.method, headers: h, redirect: 'manual',
    cf: { cacheTtl: 0, cacheEverything: false }
  };
  if (request.method !== 'GET' && request.method !== 'HEAD') init.body = request.body;

  let p = u.pathname || '/';
  // 兼容页面里残留的旧链接（已带 /__bil__/ 前缀），避免拼成双前缀 404
  if (p.startsWith(PREFIX + '/')) p = p.slice(PREFIX.length);
  else if (p === PREFIX) p = '/';
  if (p === '' || p === '/') p = '/zh-Hans';   // B 站直出 200 的真实首页
  let url = 'https://' + t.host + PREFIX + p + (u.search || '');
  let resp = null, looped = false;
  const seen = new Set();
  const setCookies = [];

  for (let i = 0; i < 6; i++) {
    if (seen.has(url)) { looped = true; break; }
    seen.add(url);
    try { resp = await fetch(new Request(url, init)); }
    catch (e) { return busy('上游暂时不可用，请稍后刷新'); }
    // 中间跳也可能种登录 Cookie，全部攒着最后一起回给浏览器
    const sc = resp.headers.get('set-cookie');
    if (sc) setCookies.push(sc);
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

  if (resp.status >= 300 && resp.status < 400) {
    const loc = resp.headers.get('location') || '/';
    const rh = new Headers({ 'Cache-Control': 'no-store' });
    rh.set('Location', loc.startsWith(SELF) ? loc : SELF + '/');
    if (setCookies.length) rh.set('Set-Cookie', setCookies[setCookies.length - 1]);
    return new Response(null, { status: resp.status, headers: rh });
  }

  const out = cleanHeaders(resp.headers);
  out.set('Cache-Control', 'no-store');
  // Headers 在 CF 里合并多个 Set-Cookie，取最后一个（网关每次种的 sid 相同）
  if (setCookies.length) out.set('Set-Cookie', setCookies[setCookies.length - 1]);

  const ct = (resp.headers.get('content-type') || '').toLowerCase();
  // HTML 里所有 B 站子域链接已由 PHP 网关统一回写到私有入口，这里不再二次改写
  if (ct.includes('text/html')) {
    out.set('Content-Type', 'text/html; charset=utf-8');
    return new Response(await resp.text(), { status: resp.status, headers: out });
  }
  return new Response(resp.body, { status: resp.status, headers: out });
}

addEventListener('fetch', e => e.respondWith(handle(e.request)));

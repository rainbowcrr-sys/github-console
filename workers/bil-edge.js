// bil-edge —— 私有转发入口，只服务 bil.rainbowcrrsys.de5.net
// 整页反代 www.bilibili.com 的桌面版真实页面（不是 iframe、不是截图、不是仿站）。
// 不在主站任何页面写出该地址；主站源码里零引用。
//
// 可选口令：把下面的 KEY 改成非空字符串，访问就必须带 ?k=<KEY> 才放行；
// 留空 = 打开即看。默认留空，严格按「访问就可以看到」交付。
const KEY = '';

const UP = 'https://www.bilibili.com';
const SELF = 'https://bil.rainbowcrrsys.de5.net';
const HOST = 'bil.rainbowcrrsys.de5.net';

const DESKTOP_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

// B 站对无 buvid3 的请求容易回 412 风控页；短缓存一份首页种下的 buvid3。
let BUV = { at: 0, cookie: '' };

function baseHeaders(extra) {
  const h = new Headers();
  h.set('User-Agent', DESKTOP_UA);
  h.set('Accept', 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8');
  h.set('Accept-Language', 'zh-CN,zh;q=0.9,en;q=0.8');
  h.set('Upgrade-Insecure-Requests', '1');
  h.set('Sec-Fetch-Dest', 'document');
  h.set('Sec-Fetch-Mode', 'navigate');
  h.set('Sec-Fetch-Site', 'none');
  h.set('Sec-Fetch-User', '?1');
  h.set('Cache-Control', 'no-cache');
  if (extra) for (const k in extra) h.set(k, extra[k]);
  return h;
}

async function buvid() {
  if (BUV.cookie && Date.now() - BUV.at < 600000) return BUV.cookie;
  try {
    const h = baseHeaders({ 'Host': 'www.bilibili.com' });
    const r = await fetch(UP + '/', {
      method: 'GET', headers: h, redirect: 'manual',
      cf: { cacheTtl: 0, cacheEverything: false }
    });
    const raw = r.headers.get('set-cookie') || '';
    // CF 可能把多个 Set-Cookie 合并成一行
    const m = /buvid3=([^;,\s]+)/.exec(raw);
    if (m) BUV = { at: Date.now(), cookie: 'buvid3=' + m[1] };
    try { await r.arrayBuffer(); } catch (e) {}
  } catch (e) {}
  return BUV.cookie;
}

function denied() {
  return new Response('Not found', {
    status: 404,
    headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' }
  });
}

function busy() {
  return new Response('上游暂时不可用，请稍后刷新', {
    status: 502,
    headers: { 'Content-Type': 'text/plain; charset=utf-8',
               'Refresh': '8', 'Cache-Control': 'no-store' }
  });
}

// 剥掉会破坏「在别的域名下正常显示」的响应头
function cleanHeaders(src) {
  const h = new Headers();
  const drop = new Set([
    'content-security-policy', 'content-security-policy-report-only',
    'x-frame-options', 'strict-transport-security',
    'content-encoding', 'content-length', 'transfer-encoding',
    'set-cookie', 'alt-svc', 'content-security-policy'
  ]);
  src.forEach((v, k) => { if (!drop.has(k.toLowerCase())) h.set(k, v); });
  return h;
}

// 把 HTML 里指回 B 站主域的绝对链接改回本域，避免一点就跳出隐藏入口。
// 资源 CDN（*.hdslb.com、*.bilivideo.cn 等）保持原样直连，浏览器可正常加载。
function rewriteHtml(t) {
  return t
    .replace(/https:\/\/www\.bilibili\.com/g, SELF)
    .replace(/http:\/\/www\.bilibili\.com/g, SELF)
    .replace(/\/\/www\.bilibili\.com/g, '//' + HOST)
    .replace(/https:\/\/bilibili\.com/g, SELF)
    .replace(/http:\/\/bilibili\.com/g, SELF)
    .replace(/\/\/bilibili\.com/g, '//' + HOST);
}

function fixLocation(loc) {
  if (!loc) return null;
  if (loc.startsWith('https://www.bilibili.com')) return SELF + loc.slice(UP.length);
  if (loc.startsWith('http://www.bilibili.com'))
    return SELF + loc.slice('http://www.bilibili.com'.length);
  if (loc.startsWith('//www.bilibili.com'))
    return 'https:' + loc.replace('//www.bilibili.com', '//' + HOST);
  if (loc.startsWith('/')) return SELF + loc;
  return loc;
}

async function handle(request) {
  const u = new URL(request.url);

  // 可选口令：KEY 非空时只认 ?k=
  if (KEY && u.searchParams.get('k') !== KEY) return denied();

  // 上游目标：路径与 query 完全同构
  const target = new URL(UP + (u.pathname || '/') + (u.search || ''));
  const h = baseHeaders({
    'Host': 'www.bilibili.com',
    'Referer': 'https://www.bilibili.com/',
    'Origin': 'https://www.bilibili.com'
  });
  // 不把本域 Cookie 带给上游；只带预热取到的 buvid3
  const buv = await buvid();
  if (buv) h.set('Cookie', buv);

  // 浏览器带来的个别头透传（Accept / Accept-Language 已固定为桌面）
  const init = {
    method: request.method,
    headers: h,
    redirect: 'manual',
    cf: { cacheTtl: 0, cacheEverything: false }
  };
  if (request.method !== 'GET' && request.method !== 'HEAD') init.body = request.body;

  let resp;
  try {
    resp = await fetch(new Request(target.toString(), init));
  } catch (e) {
    return busy();
  }

  // 重定向：改写 Location，不让浏览器跳到真实 B 站域名
  if (resp.status >= 300 && resp.status < 400) {
    const loc = fixLocation(resp.headers.get('location'));
    const rh = new Headers({ 'Cache-Control': 'no-store' });
    if (loc) rh.set('Location', loc);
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

  // 非 HTML（静态资源 / API）：原样透传，只剥掉破坏性头
  return new Response(resp.body, { status: resp.status, headers: out });
}

addEventListener('fetch', e => e.respondWith(handle(e.request)));

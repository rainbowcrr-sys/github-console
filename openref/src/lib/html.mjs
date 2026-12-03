import { SITE, SITE_NAME, DOCS_NAME, DESCRIPTION, LANG, REPO } from '../config/site.mjs';
import { esc } from './md.mjs';

// 改 CSS/JS 后必须递增这里，以及 public/sw.js 的 CACHE 版本
export const ASSET_V = 'v7';
const A = `/docs/assets`;

/** 顶栏：与主站共用一套导航，账号状态由 PHP 侧 /api/whoami 异步补 */
export function nav(active = 'docs') {
  const items = [
    ['docs',    '/docs/',        '官方文档'],
    ['articles','/articles',     '社区文章'],
    ['discuss', '/discuss',      '讨论'],
    ['weekly',  '/weekly',       '每周推荐'],
  ];
  return `<header class="site-head"><div class="site-head-in">
  <a class="site-brand" href="/">${esc(SITE_NAME)}</a>
  <nav class="site-nav">${items.map(([k, u, t]) =>
    `<a href="${u}" class="${active === k ? 'on' : ''}">${t}</a>`).join('')}</nav>
  <form class="site-search" action="/docs/search/" method="get">
    <input type="search" name="q" placeholder="搜索文档" aria-label="搜索文档">
  </form>
  <div class="site-right">
    <a class="site-icon" href="/docs/theme.html" title="外观" aria-label="外观">◐</a>
    <a class="site-icon" href="${REPO}" target="_blank" rel="noopener" title="仓库" aria-label="仓库">⌘</a>
    <span id="site-account"><a href="/login">登录</a></span>
  </div>
</div></header>`;
}

export function foot() {
  return `<footer class="site-foot"><div class="site-foot-in">
    <div><h4>${esc(DOCS_NAME)}</h4>
      <a href="/docs/">首页</a><a href="/docs/latest/">最新</a>
      <a href="/docs/categories/">分类</a><a href="/docs/tags/">标签</a></div>
    <div><h4>社区</h4>
      <a href="/articles">社区文章</a><a href="/discuss">讨论</a>
      <a href="/weekly">每周推荐</a><a href="/a/new">写文章</a></div>
    <div><h4>账号</h4>
      <a href="/login">登录</a><a href="/register">注册</a>
      <a href="/u/admin">个人页</a><a href="/star">我的收藏</a></div>
    <div><h4>订阅</h4>
      <a href="/docs/rss.xml">RSS</a><a href="/docs/opml.xml">OPML</a>
      <a href="/docs/llms.txt">llms.txt</a><a href="/docs/sitemap.xml">Sitemap</a></div>
  </div></footer>`;
}

/**
 * 通用 layout。
 * opts: title, description, active, content, sidebar, toc, extraHead, pageKind, canonical
 */
export function layout(o) {
  const title = o.title ? `${o.title} · ${SITE_NAME}` : `${DOCS_NAME} · ${SITE_NAME}`;
  const desc = o.description || DESCRIPTION;
  const canonical = o.canonical ? `${SITE}${o.canonical}` : SITE;
  const side = o.sidebar ? `<aside class="site-side"><div class="site-side-in">${o.sidebar}</div></aside>` : '';
  const toc = o.toc ? `<aside class="site-toc"><div class="site-toc-in"><div class="toc-cap">本页目录</div>${o.toc}</div></aside>` : '';
  const body = `<div class="site-body ${o.wide ? 'wide' : ''}">
    ${side}
    <main class="site-main">${o.content || ''}</main>
    ${toc}
  </div>`;
  return `<!doctype html>
<html lang="${LANG}" data-theme="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>${esc(title)}</title>
<meta name="description" content="${esc(desc)}">
<link rel="canonical" href="${esc(canonical)}">
<link rel="stylesheet" href="${A}/global.css?v=${ASSET_V}">
<link rel="icon" href="/docs/favicon.svg" type="image/svg+xml">
<link rel="alternate" type="application/rss+xml" title="${esc(SITE_NAME)}" href="/docs/rss.xml">
${o.extraHead || ''}
</head>
<body data-page="${esc(o.pageKind || 'page')}">
${nav(o.active)}
${body}
${foot()}
<script src="${A}/app.js?v=${ASSET_V}" defer></script>
<script src="${A}/search.js?v=${ASSET_V}" defer></script>
<script src="${A}/cache.js?v=${ASSET_V}" defer></script>
<script src="${A}/version.js?v=${ASSET_V}" defer></script>
</body></html>`;
}

/** 左侧分类树 */
export function sidebarHtml(cats, docs, currentUrl) {
  let h = `<div class="side-cap">目录</div><ul class="side-tree">`;
  for (const c of cats) {
    h += `<li class="side-cat"><a href="/docs/c/${c.id}/">${esc(c.name)}</a>`;
    const subs = c.subcategories || [];
    if (subs.length) {
      h += `<ul class="side-sub">`;
      for (const s of subs) {
        const inSub = docs.filter(d => d.fm.category === c.id && d.fm.subcategory === s.id);
        h += `<li><span class="side-sub-t">${esc(s.name)}</span><ul class="side-docs">`;
        for (const d of inSub) {
          h += `<li><a href="${d.url}" class="${d.url === currentUrl ? 'on' : ''}">${esc(d.fm.title)}</a></li>`;
        }
        h += `</ul></li>`;
      }
      h += `</ul>`;
    }
    h += `</li>`;
  }
  return h + `</ul>`;
}

/** 右侧 TOC */
export function tocHtml(toc) {
  if (!toc.length) return '';
  let h = '<ul class="toc-list">';
  for (const t of toc) h += `<li class="lv${t.lv}"><a href="#${esc(t.id)}">${esc(t.text)}</a></li>`;
  return h + '</ul>';
}

/** 官方文章底部：只有收藏 + 引用，没有评论/点赞/Star */
export function docActions(doc) {
  const id = esc(doc.id);
  return `<div class="doc-actions" data-doc-id="${id}" data-doc-title="${esc(doc.fm.title)}" data-doc-url="${esc(doc.url)}">
  <button type="button" class="da-btn" id="fav-btn" aria-pressed="false">
    <span class="da-ico">☆</span><span id="fav-text">收藏</span>
  </button>
  <button type="button" class="da-btn" id="quote-btn">
    <span class="da-ico">❝</span>引用到讨论
  </button>
  <span class="da-note">官方文档为只读参考，不开放评论、点赞与 Star。</span>
</div>
<div id="quote-box" class="quote-box" hidden>
  <div class="quote-box-t">引用片段</div>
  <textarea id="quote-text" rows="3" readonly></textarea>
  <div class="quote-box-row"><button type="button" class="da-btn" id="quote-copy">复制</button>
  <a class="da-btn" href="/discuss">去讨论区</a>
  <button type="button" class="da-btn ghost" id="quote-close">关闭</button></div>
</div>`;
}

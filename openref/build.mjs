#!/usr/bin/env node
/* Linux社区 · 官方文档构建器
   零依赖，只用 node: 内置模块。node build.mjs 一把生成 dist/。
   src/content/docs/**\/*.md → dist/docs/**\//index.html
   同时产出首页 / 最新 / 分类 / 标签 / 搜索 / 404 / 独立页 /
   search-index.json / sitemap.xml / robots.txt / llms.txt / llms-full.txt /
   RSS 全套（全站·分类·子分类·标签·单篇·版本组）/ OPML / rss.xsl / rss 落地页。 */
import {
  readdirSync, readFileSync, writeFileSync, mkdirSync, existsSync,
  statSync, rmSync, copyFileSync
} from 'node:fs';
import { join, dirname, relative, basename, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SITE, SITE_NAME, DOCS_NAME, DESCRIPTION, REPO, AUTHOR_OFFICIAL } from './src/config/site.mjs';
import { categories, catName, subName, asciiSlug } from './src/data/taxonomy.mjs';
import { renderMarkdown, esc, description as mkDesc, parseFrontmatter } from './src/lib/md.mjs';
import { layout, sidebarHtml, tocHtml, docActions, ASSET_V } from './src/lib/html.mjs';

const ROOT = dirname(fileURLToPath(import.meta.url));
const DOCS_SRC = join(ROOT, 'src/content/docs');
const PAGES_SRC = join(ROOT, 'src/content/pages');
const DIST = join(ROOT, 'dist');
const PUBLIC = join(ROOT, 'public');
const STYLES = join(ROOT, 'src/styles');
const ASSETS = join(ROOT, 'src/assets');

rmSync(DIST, { recursive: true, force: true });
mkdirSync(DIST, { recursive: true });

function write(rel, content) {
  const p = join(DIST, rel.replace(/^\//, ''));
  mkdirSync(dirname(p), { recursive: true });
  writeFileSync(p, content, 'utf8');
}
function walk(dir, ext = '.md') {
  const out = [];
  if (!existsSync(dir)) return out;
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, e.name);
    if (e.isDirectory()) out.push(...walk(p, ext));
    else if (e.name.endsWith(ext)) out.push(p);
  }
  return out;
}
const iso = s => /^\d{4}-\d{2}-\d{2}$/.test(String(s || '')) ? String(s) : '2026-01-01';
const rssDate = s => new Date(iso(s) + 'T00:00:00Z').toUTCString();
const abs = u => SITE + u;

/* ───────── 1. 收集文档（含版本组） ───────── */
const docs = [];
const groups = [];
for (const file of walk(DOCS_SRC)) {
  const rel = relative(DOCS_SRC, file).replace(/\\/g, '/');
  const dir = dirname(rel) === '.' ? '' : dirname(rel);
  const metaPath = join(DOCS_SRC, dir, 'meta.json');
  const isGroup = existsSync(metaPath) && statSync(file).isFile() && dir !== '';
  if (isGroup) continue;                       // 组文件单独处理
  const src = readFileSync(file, 'utf8');
  const r = renderMarkdown(src);
  const fm = r.data;
  if (fm.draft === true || fm.draft === 'true') continue;
  const slug = basename(file, '.md');
  const url = '/docs/' + (dir ? dir + '/' : '') + slug + '/';
  docs.push({
    id: 'doc_' + (dir ? dir + '/' : '') + slug,
    file, rel, dir, slug, url, src,
    fm: { ...fm, title: fm.title || slug, tags: Array.isArray(fm.tags) ? fm.tags : [],
          category: fm.category || 'dev', subcategory: fm.subcategory || '' },
    html: r.html, toc: r.toc, firstParagraph: r.firstParagraph,
    desc: mkDesc(fm, r),
    date: iso(fm.updated || fm.pubDate),
    pubDate: iso(fm.pubDate),
    official: !fm.author || fm.author === AUTHOR_OFFICIAL,
  });
}

/* 版本组：按 pubDate 最大判定最新版，对外只有一个 URL */
for (const metaFile of walk(DOCS_SRC, 'meta.json')) {
  const dir = dirname(relative(DOCS_SRC, metaFile)).replace(/\\/g, '/');
  const meta = JSON.parse(readFileSync(metaFile, 'utf8'));
  const members = (meta.files || []).map(f => {
    const p = join(DOCS_SRC, dir, f);
    if (!existsSync(p)) return null;
    const src = readFileSync(p, 'utf8');
    const r = renderMarkdown(src);
    return {
      file: f, src, html: r.html, toc: r.toc, firstParagraph: r.firstParagraph,
      fm: { ...r.data, title: r.data.title || meta.group,
            tags: Array.isArray(r.data.tags) ? r.data.tags : [],
            category: r.data.category || 'dev', subcategory: r.data.subcategory || '' },
      desc: mkDesc(r.data, r), date: iso(r.data.updated || r.data.pubDate),
      pubDate: iso(r.data.pubDate), version: r.data.version || f,
      env: r.data.env || '',
    };
  }).filter(Boolean).sort((a, b) => a.pubDate.localeCompare(b.pubDate));
  if (!members.length) continue;
  const latest = members[members.length - 1];
  const url = '/docs/' + dir + '/';
  const g = {
    id: 'doc_' + dir, dir, url, meta, members, latest,
    fm: { ...latest.fm, title: meta.group, tags: latest.fm.tags,
          category: latest.fm.category, subcategory: latest.fm.subcategory },
    desc: latest.desc, date: latest.date, pubDate: latest.pubDate,
    official: true, isGroup: true, toc: latest.toc,
  };
  groups.push(g);
  docs.push(g);
}

docs.sort((a, b) => b.date.localeCompare(a.date));
const publicDocs = docs.filter(d => !(d.isGroup && false)); // 版本组最新版也进首页（占一个条目）
const mainDocs = docs.filter(d => d.isGroup ? true : true);

/* ───────── 2. 页面组件 ───────── */
const sb = u => sidebarHtml(categories, docs.filter(d => !d.isGroup), u);
function entryHtml(d) {
  const cat = catName(d.fm.category);
  const sub = d.fm.subcategory ? subName(d.fm.category, d.fm.subcategory) : '';
  return `<article class="entry">
  <div class="entry-cat"><a href="/docs/c/${esc(d.fm.category)}/">${esc(cat)}</a>` +
    (sub ? `<span class="sep">/</span><span>${esc(sub)}</span>` : '') + `</div>
  <h3><a href="${esc(d.url)}">${esc(d.fm.title)}</a>` +
    (d.isGroup ? `<span class="label">多版本</span>` : '') +
    (d.official ? `<span class="label official">官方</span>` : `<span class="label">投稿</span>`) + `</h3>
  <p class="entry-sum">${esc(d.desc)}</p>
  <div class="entry-meta"><time>${esc(d.pubDate)}</time>` +
    (d.fm.updated ? `<span>更新 ${esc(iso(d.fm.updated))}</span>` : '') +
    d.fm.tags.slice(0, 4).map(t => `<span class="tag">#${esc(t)}</span>`).join('') +
    `</div></article>`;
}
function box(title, rows, more) {
  return `<div class="box"><div class="box-head"><h2>${esc(title)}</h2>` +
    (more ? `<a class="more" href="${esc(more[1])}">${esc(more[0])}</a>` : '') + `</div>` +
    (rows || `<div class="box-empty">暂无内容</div>`) + `</div>`;
}
function row(d) {
  return `<div class="box-row"><a class="t" href="${esc(d.url)}">${esc(d.fm.title)}</a>` +
    `<span class="label">${esc(catName(d.fm.category))}</span>` +
    `<span class="m">${esc(d.pubDate)}</span></div>`;
}

/* ───────── 3. 文章页 ───────── */
for (const d of docs) {
  let content;
  const crumbs = `<div class="crumbs"><a href="/docs/">${esc(DOCS_NAME)}</a><span>/</span>` +
    `<a href="/docs/c/${esc(d.fm.category)}/">${esc(catName(d.fm.category))}</a>` +
    (d.fm.subcategory ? `<span>/</span><span>${esc(subName(d.fm.category, d.fm.subcategory))}</span>` : '') +
    `</div>`;
  const meta = `<div class="doc-meta"><span>${esc(d.pubDate)}</span>` +
    (d.fm.updated ? `<span>更新于 ${esc(iso(d.fm.updated))}</span>` : '') +
    `<span>${esc(AUTHOR_OFFICIAL)}</span>` +
    `<span class="label official">官方</span></div>`;

  if (d.isGroup) {
    const btns = d.members.map((m, i) =>
      `<button type="button" data-v="${esc(String(i))}" class="${i === d.members.length - 1 ? 'on' : ''}">` +
      `${esc(m.version)}</button>`).join('');
    const panes = d.members.map((m, i) =>
      `<div class="version-pane ${i === d.members.length - 1 ? 'on' : ''}" id="vp-${i}">` +
      `<div class="md-body">${m.html}</div></div>`).join('');
    content = `<article class="article">${crumbs}<h1>${esc(d.fm.title)}</h1>${meta}` +
      `<div class="version-bar"><div class="version-bar-t">版本时间线 · 点选只换正文，地址栏不变</div>` +
      `<div class="version-list">${btns}</div></div>${panes}</article>`;
  } else {
    content = `<article class="article">${crumbs}<h1>${esc(d.fm.title)}</h1>${meta}` +
      `<div class="md-body">${d.html}</div></article>`;
  }
  content += docActions(d);
  write(d.url + 'index.html', layout({
    title: d.fm.title, description: d.desc, active: 'docs', pageKind: 'doc',
    canonical: d.url, content, sidebar: sb(d.url), toc: tocHtml(d.toc),
  }));
  // 单篇 RSS
  write('/docs/rss/' + d.id.replace(/^doc_/, '').replace(/\//g, '-') + '.xml',
    rssFeed(`${d.fm.title} · ${SITE_NAME}`, d.desc, [d], '/docs/rss/' + d.id.replace(/^doc_/, '') + '.xml'));
}

/* ───────── 4. 首页 / 最新 / 分类 / 标签 ───────── */
const stats = `<div class="page-stats">
  <div><b>${mainDocs.length}</b><span>条目</span></div>
  <div><b>${categories.length}</b><span>大类</span></div>
  <div><b>${categories.reduce((n, c) => n + (c.subcategories || []).length, 0)}</b><span>子类</span></div>
  <div><b>${new Set(mainDocs.flatMap(d => d.fm.tags)).size}</b><span>标签</span></div>
  <div><b>${new Date().toISOString().slice(0, 10)}</b><span>构建日期</span></div>
</div>`;
const homeHead = `<div class="page-head"><h1>${esc(DOCS_NAME)}</h1>
  <p>${esc(DESCRIPTION)}</p>${stats}</div>`;
const sideBoxes = box('最近更新', mainDocs.slice(0, 6).map(row).join(''), ['全部', '/docs/latest/']) +
  box('分类', categories.map(c => `<div class="box-row"><a class="t" href="/docs/c/${esc(c.id)}/">${esc(c.name)}</a>` +
    `<span class="m">${mainDocs.filter(d => d.fm.category === c.id).length}</span></div>`).join(''), ['全部分类', '/docs/categories/']);
write('/docs/index.html', layout({
  title: DOCS_NAME, description: DESCRIPTION, active: 'docs', pageKind: 'home',
  canonical: '/docs/', content: homeHead + sideBoxes +
    `<div class="box"><div class="box-head"><h2>全部条目</h2></div><div class="box-body">` +
    (mainDocs.map(entryHtml).join('') || '<div class="box-empty">暂无内容</div>') + `</div></div>`,
  sidebar: sb('/docs/'),
}));
write('/docs/latest/index.html', layout({
  title: '最新', active: 'docs',
  content: `<div class="page-head"><h1>最新</h1><p>按发布时间排列。</p></div>` +
    box('全部条目', mainDocs.map(row).join('')), sidebar: sb(''),
}));
write('/docs/categories/index.html', layout({
  title: '分类', active: 'docs',
  content: `<div class="page-head"><h1>分类</h1></div><div class="cat-grid">` +
    categories.map(c => `<div class="cat-card"><h3>${esc(c.name)}</h3><p>${esc(c.description || '')}</p>` +
      (c.subcategories || []).map(s => `<a href="/docs/c/${esc(c.id)}/${esc(s.id)}/">${esc(s.name)}</a>`).join('') +
      `</div>`).join('') + `</div>`, sidebar: sb(''),
}));
for (const c of categories) {
  const inCat = mainDocs.filter(d => d.fm.category === c.id);
  write(`/docs/c/${c.id}/index.html`, layout({
    title: c.name, active: 'docs',
    content: `<div class="page-head"><h1>${esc(c.name)}</h1><p>${esc(c.description || '')}</p></div>` +
      box(`${c.name} · ${inCat.length} 篇`, inCat.map(row).join('')), sidebar: sb(''),
  }));
  for (const s of c.subcategories || []) {
    const inSub = mainDocs.filter(d => d.fm.category === c.id && d.fm.subcategory === s.id);
    write(`/docs/c/${c.id}/${s.id}/index.html`, layout({
      title: s.name, active: 'docs',
      content: `<div class="page-head"><h1>${esc(c.name)} / ${esc(s.name)}</h1></div>` +
        box(`${s.name} · ${inSub.length} 篇`, inSub.map(row).join('')), sidebar: sb(''),
    }));
    // 子分类 RSS
    write(`/docs/rss/${c.id}-${s.id}.xml`, rssFeed(`${c.name} / ${s.name}`, '', inSub));
  }
  // 分类 RSS
  write(`/docs/rss/${c.id}.xml`, rssFeed(`${c.name} · ${SITE_NAME}`, c.description || '', inCat));
}

const tagMap = new Map();
for (const d of mainDocs) for (const t of d.fm.tags) {
  if (!tagMap.has(t)) tagMap.set(t, []);
  tagMap.get(t).push(d);
}
const tags = [...tagMap.entries()].sort((a, b) => b[1].length - a[1].length);
write('/docs/tags/index.html', layout({
  title: '标签', active: 'docs',
  content: `<div class="page-head"><h1>标签</h1></div><div class="tag-cloud">` +
    tags.map(([t, list]) => {
      const slug = asciiSlug(t);
      return `<a href="/docs/t/${slug}/">${esc(t)}<b>${list.length}</b></a>`;
    }).join('') + `</div>`, sidebar: sb(''),
}));
for (const [t, list] of tags) {
  const slug = asciiSlug(t);
  write(`/docs/t/${slug}/index.html`, layout({
    title: '标签 · ' + t, active: 'docs',
    content: `<div class="page-head"><h1>#${esc(t)}</h1></div>` + box(`${list.length} 篇`, list.map(row).join('')),
    sidebar: sb(''),
  }));
  write(`/docs/rss/tag-${slug}.xml`, rssFeed(`标签 ${t} · ${SITE_NAME}`, '', list));
}

/* ───────── 5. 搜索 / 404 / 独立页 ───────── */
const searchIndex = mainDocs.map(d => ({
  title: d.fm.title, url: d.url, description: d.desc,
  category: catName(d.fm.category), date: d.pubDate, tags: d.fm.tags,
  text: (d.isGroup ? d.members.map(m => m.firstParagraph).join(' ') : d.firstParagraph) +
        ' ' + (d.isGroup ? d.members.map(m => m.src).join(' ') : d.src)
          .replace(/^---[\s\S]*?---/, '').slice(0, 4000),
}));
write('/docs/search-index.json', JSON.stringify({ version: ASSET_V, docs: searchIndex }, null, 2));
write('/docs/search/index.html', layout({
  title: '搜索', active: 'docs', pageKind: 'search',
  content: `<div class="page-head"><h1>搜索</h1></div>` +
    `<div class="search-box"><input id="search-input" type="search" placeholder="标题、正文、标签" autofocus>` +
    `<p class="search-hint">不建倒排索引，请求时扫描本地 JSON。</p></div><div id="search-results"></div>`,
  sidebar: sb(''),
}));
write('/docs/404.html', layout({
  title: '404', active: 'docs', wide: true,
  content: `<div class="page-head"><h1>404</h1><p>页面不存在。</p></div>` +
    box('返回', `<div class="box-row"><a class="t" href="/docs/">文档首页</a></div>`),
}));
const pageFiles = walk(PAGES_SRC);
const pageUrlMap = { '隐私': '/privacy/', '使用教程': '/guide/' };
for (const f of pageFiles) {
  const rel = relative(PAGES_SRC, f).replace(/\\/g, '/');
  const seg = dirname(rel) === '.' ? basename(f, '.md') : dirname(rel).split('/')[0];
  const url = pageUrlMap[seg] || '/' + asciiSlug(seg) + '/';
  const r = renderMarkdown(readFileSync(f, 'utf8'));
  write(url + 'index.html', layout({
    title: r.data.title || seg, description: r.data.description || '', active: 'docs', wide: true,
    content: `<article class="article"><h1>${esc(r.data.title || seg)}</h1>` +
      `<div class="md-body">${r.html}</div></article>`,
  }));
}

/* ───────── 6. sitemap / robots / llms ───────── */
const allUrls = ['/docs/', '/docs/latest/', '/docs/categories/', '/docs/tags/', '/docs/search/', '/privacy/', '/guide/',
  ...mainDocs.map(d => d.url),
  ...categories.map(c => `/docs/c/${c.id}/`),
  ...categories.flatMap(c => (c.subcategories || []).map(s => `/docs/c/${c.id}/${s.id}/`)),
  ...tags.map(([t]) => `/docs/t/${asciiSlug(t)}/`)];
write('/docs/sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>\n` +
  `<?xml-stylesheet type="text/xsl" href="/docs/rss.xsl"?>\n` +
  `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">` +
  allUrls.map(u => `<url><loc>${esc(abs(u))}</loc><lastmod>${new Date().toISOString().slice(0, 10)}</lastmod></url>`).join('') +
  `</urlset>\n`);
copyFileSync(join(PUBLIC, 'robots.txt'), join(DIST, 'docs/robots.txt'));
let llms = `# ${SITE_NAME} · ${DOCS_NAME}\n\n> ${DESCRIPTION}\n\n`;
for (const c of categories) {
  llms += `## ${c.name}\n\n`;
  for (const d of mainDocs.filter(x => x.fm.category === c.id))
    llms += `- [${d.fm.title}](${abs(d.url)}): ${d.desc}\n`;
  llms += '\n';
}
write('/docs/llms.txt', llms);
write('/docs/llms-full.txt', llms + '\n---\n\n' + mainDocs.map(d =>
  `# ${d.fm.title}\n\n${d.desc}\n\n` +
  (d.isGroup ? d.members.map(m => `## ${m.version}\n\n${m.src}`).join('\n\n') : d.src)
).join('\n\n---\n\n'));

/* ───────── 7. RSS / OPML / rss.xsl / rss 落地页 ───────── */
function rssFeed(title, desc, list, self) {
  return `<?xml version="1.0" encoding="UTF-8"?>\n` +
    `<?xml-stylesheet type="text/xsl" href="/docs/rss.xsl"?>\n` +
    `<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"><channel>` +
    `<title>${esc(title)}</title><link>${esc(SITE + '/docs/')}</link>` +
    `<description>${esc(desc || DESCRIPTION)}</description><language>zh-CN</language>` +
    `<atom:link href="${esc(SITE + (self || '/docs/rss.xml'))}" rel="self" type="application/rss+xml"/>` +
    list.map(d => `<item><title>${esc(d.fm.title)}</title><link>${esc(abs(d.url))}</link>` +
      `<guid isPermaLink="true">${esc(abs(d.url))}</guid><pubDate>${rssDate(d.date)}</pubDate>` +
      `<description>${esc(d.desc)}</description>` +
      d.fm.tags.map(t => `<category>${esc(t)}</category>`).join('') + `</item>`).join('') +
    `</channel></rss>\n`;
}
write('/docs/rss.xml', rssFeed(`${SITE_NAME} · ${DOCS_NAME}`, DESCRIPTION, mainDocs));
for (const g of groups) write('/docs/rss/group-' + g.dir.replace(/\//g, '-') + '.xml',
  rssFeed(`${g.meta.group} · 版本组`, g.desc, [{ ...g, date: g.latest.date }]));
const feeds = [{ t: '全站', u: '/docs/rss.xml' },
  ...categories.map(c => ({ t: c.name, u: `/docs/rss/${c.id}.xml` })),
  ...categories.flatMap(c => (c.subcategories || []).map(s =>
    ({ t: `${c.name} / ${s.name}`, u: `/docs/rss/${c.id}-${s.id}.xml` }))),
  ...tags.map(([t]) => ({ t: '标签 ' + t, u: `/docs/rss/tag-${asciiSlug(t)}.xml` }))];
write('/docs/opml.xml', `<?xml version="1.0" encoding="UTF-8"?>\n<opml version="2.0"><head><title>${esc(SITE_NAME)}</title></head><body>` +
  feeds.map(f => `<outline type="rss" text="${esc(f.t)}" title="${esc(f.t)}" xmlUrl="${esc(abs(f.u))}"/>`).join('') +
  `</body></opml>\n`);
copyFileSync(join(PUBLIC, 'rss.xsl'), join(DIST, 'docs/rss.xsl'));
write('/docs/rss/index.html', layout({
  title: '订阅', active: 'docs', wide: true,
  content: `<div class="page-head"><h1>订阅</h1><p>RSS 与 OPML，按分类、子类、标签、单篇、版本组切分。</p></div>` +
    box('订阅源', feeds.map(f => `<div class="box-row"><a class="t" href="${esc(f.u)}">${esc(f.t)}</a>` +
      `<a class="m" href="${esc(f.u)}">XML</a></div>`).join('')),
}));
for (const d of docs) {
  const p = '/docs/rss/' + d.id.replace(/^doc_/, '').replace(/\//g, '-') + '.xml';
  write(p, rssFeed(`${d.fm.title} · ${SITE_NAME}`, d.desc, [{ ...d, date: d.date }], p));
}

/* ───────── 8. 静态资源 ───────── */
mkdirSync(join(DIST, 'docs/assets'), { recursive: true });
copyFileSync(join(STYLES, 'global.css'), join(DIST, 'docs/assets/global.css'));
for (const f of readdirSync(ASSETS)) copyFileSync(join(ASSETS, f), join(DIST, 'docs/assets/' + f));
copyFileSync(join(PUBLIC, 'favicon.svg'), join(DIST, 'docs/favicon.svg'));
copyFileSync(join(PUBLIC, 'sw.js'), join(DIST, 'sw.js'));
copyFileSync(join(PUBLIC, '.nojekyll'), join(DIST, '.nojekyll'));
write('/docs/theme.html', layout({
  title: '外观', active: 'docs', wide: true,
  content: `<div class="page-head"><h1>外观</h1></div><div class="box"><div class="box-body">` +
    `<p>点击顶栏 ◐ 在亮色与暗色之间切换，选择保存在本机。</p></div></div>`,
}));

console.log(`build: ${docs.length} docs / ${groups.length} groups / ${allUrls.length} urls / ${feeds.length} feeds / ASSET_V=${ASSET_V}`);
console.log(`dist:  ${DIST}`);

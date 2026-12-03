---
title: 零依赖 Node 静态站点构建器
description: 只用 node: 内置模块，把 Markdown 目录编译成可直接被 nginx 托管的 dist/。
pubDate: 2026-11-12
tags: [Node.js, 静态站点, 构建]
category: dev
subcategory: node
author: rainbowcrr-sys
draft: false
---

## 约束

- 禁止引入任何 npm 包
- 禁止引入前端框架
- 路径即 URL，文件名即 slug
- 所有站内链接使用根绝对路径
- 构建产物必须能直接被 nginx 托管

只用 `node:fs`、`node:path`、`node:url` 三个内置模块就够了。

## 构建主循环

```js
import { readdirSync, readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { join, dirname, relative } from 'node:path';

function walk(dir) {
  const out = [];
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, e.name);
    if (e.isDirectory()) out.push(...walk(p));
    else if (e.name.endsWith('.md')) out.push(p);
  }
  return out;
}

for (const file of walk('src/content/docs')) {
  const src = readFileSync(file, 'utf8');
  const { html, data } = renderMarkdown(src);
  const url = '/docs/' + relative('src/content/docs', file)
    .replace(/\.md$/, '/').replace(/index\.md$/, '');
  const target = join('dist', url, 'index.html');
  mkdirSync(dirname(target), { recursive: true });
  writeFileSync(target, layout({ content: html, title: data.title }));
}
```

:::tip 为什么用目录 + index.html
`/docs/dev/node/foo/` 这种 URL 在静态托管下天然映射到 `foo/index.html`，不需要 nginx 重写规则，也不依赖任何后端。
:::

## 一次构建要顺带产出什么

- [x] 文章页、首页、最新列表
- [x] 分类归档、标签归档、搜索页、404
- [x] `search-index.json`
- [x] `sitemap.xml`、`robots.txt`、`llms.txt`、`llms-full.txt`
- [x] RSS 全套与 OPML
- [ ] 数据库、后台、运行时依赖（故意没有）

新增一个 `.md` 后跑一次 `node build.mjs`，以上全部自动更新，零手动改动。

## 缓存版本

改 CSS 或 JS 后必须同时递增两个常量：

```js
export const ASSET_V = 'v7';          // src/lib/html.mjs
const CACHE = 'lc-docs-v7';           // public/sw.js
```

:::warn 少改一处会怎样
浏览器或 Service Worker 会继续吃旧缓存，你会以为自己改的代码没生效。这是静态站最常被误判成「部署失败」的原因。
:::

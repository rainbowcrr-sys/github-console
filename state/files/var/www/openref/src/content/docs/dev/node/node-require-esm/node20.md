---
title: 在 CommonJS 里加载 ESM 模块
description: Node 20 环境下只能走动态 import()。
pubDate: 2026-08-14
tags: [Node.js, ESM, CommonJS]
category: dev
subcategory: node
author: rainbowcrr-sys
draft: false
series: node-require-esm
version: Node 20
env: Node.js 20.x
---

## 结论

Node 20 里 `require()` 一个纯 ESM 包会抛 `ERR_REQUIRE_ESM`。唯一稳定做法是动态 `import()`。

```js
// cjs 文件
async function main() {
  const { readFile } = await import('node:fs/promises');
  const mod = await import('./esm-only.mjs');
  mod.run(await readFile('./data.txt', 'utf8'));
}
main();
```

:::warn 不能同步
`import()` 返回 Promise，调用点必须在 async 上下文里。想包一层同步函数会让顶层初始化顺序变得很难推理。
:::

## 兼容写法

- 把入口改成 `.mjs`
- 或在 `package.json` 加 `"type": "module"`
- 或给依赖锁定同时提供 CJS 出口的旧版本

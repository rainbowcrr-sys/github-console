---
title: 在 CommonJS 里加载 ESM 模块
description: Node 22 起可实验性同步 require() ESM，本文给出迁移判断。
pubDate: 2026-11-28
tags: [Node.js, ESM, CommonJS]
category: dev
subcategory: node
author: rainbowcrr-sys
draft: false
series: node-require-esm
version: Node 22
env: Node.js 22.12+
---

## 变化

Node 22.12 起，对**没有顶层 await** 的 ESM 模块，`require()` 可以同步返回命名空间对象，不再需要 `--experimental-require-module`。

```js
// Node 22.12+，同步可用
const mod = require('./esm-only.mjs');
mod.run();
```

## 仍然要留 import() 的情况

| 条件 | 选择 |
| --- | --- |
| 模块含顶层 await | 必须 `import()` |
| 需要兼容 Node 20 | 必须 `import()` |
| 纯同步、锁 Node 22.12+ | 可以 `require()` |

:::tip 判断依据
先 `node -p "process.version"`，再决定用哪套写法。别在库代码里假设调用方的 Node 版本。
:::

## 迁移清单

- [x] 确认部署环境 ≥ 22.12
- [x] 检查依赖树里是否有顶层 await
- [ ] 移除不再需要的 async 包装
- [ ] 更新 CI 矩阵，删掉 20.x 之外的兜底分支

---
title: 保姆级原理与写作教程
description: 从一次点击到数据持久化，完整讲清技术链、md 写法、编辑器草稿、OpenClaw 本地大模型与换机不丢数据的原因。
pubDate: 2026-12-03
author: rainbowcrr-sys
draft: false
---


> 这份文档从「你在手机上点一下链接」开始，一直讲到「我该怎么写一篇 md、换机器后数据为什么还在」。
> 建议按顺序读一遍，之后当手册查。所有命令都可以直接复制。

---

## 0. 一分钟先看懂

你的站是**两套系统拼在一个域名上**：

```
rainbowcrrsys.de5.net
├── /docs/…        官方文档站  → 零依赖 Node 构建器生成的纯静态 HTML
├── /articles      社区文章    → PHP + 数据文件
├── /discuss       讨论        → PHP + 数据文件
├── /weekly        每周推荐    → PHP 算分
├── /u/… /login …  账号系统    → PHP + 会话
└── /api/…         只读/收藏接口
```

- **官方文章**：你在电脑上写 `.md` 文件 → `node build.mjs` 一把生成整站静态页 → nginx 直接吐 HTML。没有数据库、没有后端、没有 npm 依赖。
- **社区文章 / 讨论 / 账号**：PHP 前端控制器接管，数据存在服务器目录里的 `.d` 文件。
- **机器每 1~3 小时销毁一次**，但域名不变、数据不丢，因为源码、配置、静态页全在 GitHub 仓库，账号与内容在加密保险箱里，换机器时自动解回原路径。

---

## 1. 一次点击到底走了哪些路

以打开 `https://rainbowcrrsys.de5.net/docs/` 为例，完整链路：

1. **浏览器** 向固定域名发 HTTPS 请求。
2. **Cloudflare 边缘 Worker（site-edge）** 接住它。Worker 不存内容，只做一件事：读 `services.json`，拿到「当前哪台机器在服务」。
3. Worker 会从**三个地方并发读**这份状态（API、raw、仓库镜像），取 `version` 最大的一份。任一源被缓存或限流都不影响，读失败就沿用上次的值。
4. 状态不是 `ready` → 返回 503「服务切换中，请刷新」，**绝不把半启动的机器露出去**。
5. 状态 `ready` → Worker 把请求**原样改写 Host 后回源**到 `services.json` 里的隧道地址（形如 `https://xxx.trycloudflare.com`）。回源 5xx 就返回「服务正在恢复」。
6. **cloudflared 隧道** 把请求送进当前那台临时 VM 的 **nginx :80**。
7. nginx 按路径分流：
   - `/docs/…` → `location ^~ /docs/`，`try_files $uri $uri/index.html /docs/404.html`，**纯静态，完全不进 PHP**；
   - `/assets/…` → 直接读文件；
   - `/community-data/…`、`.git` → `deny all`；
   - 其它 → `try_files $uri $uri/ /index.php?$query_string` 交给 **PHP 前端控制器**。
8. PHP 根据 `/articles`、`/discuss`、`/u/admin`、`/api/whoami` 等路径调对应函数，读 `.d` 数据文件，输出 HTML。
9. 页面里引用的 `/docs/assets/global.css`、`app.js`、`search.js` 等，也是第 7 步的静态分支，带 7 天缓存。

**关键点**：域名是固定的，隧道是变的。变的那一层被 Worker + `services.json` 藏起来了，所以你手机上收藏的链接永远有效。

---

## 2. 为什么机器一直换，地址却不变

GitHub 托管的 runner 是**一次性**的：job 结束，磁盘、内存、进程全没。为了让站「一直在」，用了接力：

| 角色 | 干什么 |
| --- | --- |
| `session.yml` | 当前服务的机器，随机活 1~3 小时 |
| `standby.yml` | 影子机提前预热，旧机继续正常服务 |
| `restore.sh` | 新机启动时把整站还原出来 |
| `services.json` | 状态清单：`switching` / `ready` + 新隧道地址 |
| 边缘 Worker | 读状态决定回源到旧机还是新机 |

接力顺序（**不能反**）：

1. 新机下载快照 → 验 HMAC → 解密 → 按原路径解回 `/`；
2. **交还属主**给 `www-data`（这一步漏了，php-fpm 读不到用户表，全站会变匿名）；
3. 起 nginx / php-fpm / sshd / cloudflared；
4. 本机健康检查全绿，才把 `services.json` 标成 `ready` 并写入新隧道；
5. Worker 看到新 `version` 自动切流量；
6. 旧机保温 8 分钟后被平台回收。

所以你会短暂看到「服务切换中，请刷新」，10 秒后自动好，不需要改任何链接。

---

## 3. 数据到底存在哪（三层）

### 第 1 层：仓库明文（公开、可版本回溯）

- `community/*.php` — 全部 PHP 源码
- `assets/app.css`、`md-editor.js` — 主站样式与编辑器
- `openref/build.mjs`、`src/…`、`dist/…` — 官方文档站源码 + 构建产物
- `state/restore.sh`、`scripts/autosave.py`、`persist.py` 等 — 还原与同步脚本
- `.github/workflows/*.yml` — 接力、部署、周榜
- `workers/site-edge.js` 等 — 边缘 Worker 代码
- `state/files/…`、`state/autosave/snap_*/…` — 服务器文件树快照（分片）

### 第 2 层：加密保险箱（`community-data`，仓库里只有密文）

目录 `/var/www/community-data/`，里面是 PHP 直接读写的数据文件：

| 文件 | 内容 |
| --- | --- |
| `users.d` | 账号、口令**单向哈希**、注册时间、简介、别名 |
| `sessions.d` | 登录会话 |
| `articles.d` / `articles/` | 文章索引与正文 |
| `threads.d` / `replies` | 讨论与回复 |
| `boards.d` | 讨论板块 |
| `stars.d` / `likes` / `favorites.d` | Star、赞、**官方文档收藏** |
| `follows.d` / `friends.d` / `notices.d` | 关注、好友、通知 |

打包用 AES-256-CBC + PBKDF2（20 万轮）+ HMAC 验签，**密文包进仓库，密钥不进仓库**。公共仓库里同时有密文和解码代码，只要密钥也在就形同虚设；所以密钥由平台 Secret 注入到内存里的 tmpfs，机器销毁即消失。

### 第 3 层：平台 Secret

`DATA_ENC_KEY`、`CF_API_TOKEN`、`CF_ACCOUNT_ID`、`PANEL_KEY` 等。只在 workflow 启动那一瞬注入，**任何文件里都读不到明文**。

> 一句话：**源码在仓库、用户数据在加密包、钥匙在平台**。三样分开，缺一样都解不开。

---

## 4. 换机器时数据怎么回来

`state/restore.sh` 每次新 VM 启动都会跑：

1. 卸掉 Apache / 面板，确认 80 归 nginx；
2. 装齐 nginx + php-fpm + php-cli + nodejs；
3. 下载加密包 → 验 HMAC → 解密 → `tar xzf - -C /` 按**原路径**解回；
4. `chown -R www-data:www-data /var/www/community-data`；
5. 重放安装状态、清默认欢迎页；
6. 重启 nginx / php-fpm / sshd；
7. 幂等修一遍 nginx 路由（放行 `/articles`、挂 `/docs/`、移除已下线入口）；
8. 若静态站缺失，从仓库 `openref/full.tar.gz` 整包解回 `dist/`；
9. 开隧道 → 写 `services.json` → 健康检查 → 标 `ready`。

日常还有 **`autosave.py`** 每 3~10 分钟跑一次：把服务器文件树打包、分片、写 `state/autosave/manifest.json`，并同步刷新加密包。所以除了「刚写完还没到下一次打包」这个窗口，改过的东西都在仓库里了。

---

## 5. 站上每个页面谁负责

| 路径 | 谁 | 说明 |
| --- | --- | --- |
| `/` | PHP | 302 跳到 `/docs/`，进去先看到官方文档 |
| `/docs/` | 静态 HTML | 官方文档首页：三栏（目录 / 条目 / 本页目录）、Box 列表、统计 |
| `/docs/latest/`、`/c/…/`、`/t/…/` | 静态 | 最新、分类归档、标签归档 |
| `/docs/search/` | 静态 + JS | 读 `search-index.json` 纯前端检索 |
| `/docs/rss.xml`、`/opml.xml`、`/rss/…` | 静态 | 全站/分类/子类/标签/单篇/版本组订阅 |
| `/docs/llms.txt`、`llms-full.txt` | 静态 | 给 AI 读的索引与全文 |
| `/articles` | PHP | **社区文章独立页**，只有成员文章 |
| `/discuss` | PHP | **讨论独立页**，按板块筛 |
| `/weekly` | PHP | 周榜，按 Star×3 + 赞×2 + 浏览×1 |
| `/u/admin` | PHP | 个人页：左头像卡 + 右内容，两栏不重叠 |
| `/login`、`/register`、`/a/new` | PHP | 注册登录、写文章 |
| `/api/whoami` | PHP/JSON | 静态页靠它补顶栏账号状态 |
| `/api/fav` | PHP/JSON | 官方文档的收藏读写 |
| `/sw.js` | 静态 | Service Worker，只缓存 `/docs/` 静态资源 |

### 官方文章的互动规则（你定的）

- **能**：点「收藏」、点「引用到讨论」（生成带标题+URL+选中文字的引用块）、浏览、搜索、RSS 订阅。
- **不能**：评论、点赞、Star、发帖。
- 页面上有一行明确说明：`官方文档为只读参考，不开放评论、点赞与 Star。`
- 社区文章和讨论才走完整的 `interact_bar` + `reply_block`，官方文章页直接跳过这两块。

---

## 6. 官方文档站：零依赖 Node 构建器

### 一句话架构

```
src/content/docs/**/*.md
        ↓  node build.mjs   （只用 node: 内置模块）
解析 frontmatter → 渲染 Markdown → 组装 HTML
        ↓
      dist/                （纯静态，nginx root 指向它）
```

**零依赖**：没有 `package.json` 依赖、没有打包器、没有框架、没有数据库、没有后端。构建器只用 `node:fs`、`node:path`、`node:url`。前端四个 JS 全是原生 IIFE。

### 一次构建产出什么

文章页、首页、最新列表、分类/子类归档、标签归档、搜索页、404、独立页面，以及：

- `search-index.json`
- `sitemap.xml`、`robots.txt`
- `llms.txt`、`llms-full.txt`
- RSS 全套：全站 / 分类 / 子分类 / 标签 / 单篇 / 版本组
- `opml.xml`、`rss.xsl`、`/rss/` 落地页

**新增一个 md → 跑一次构建 → 以上全部自动更新，零手动改动。**

### 目录结构（部署保留项）

```
openref/
├── build.mjs                  构建器，全部逻辑在这
├── src/
│   ├── config/site.mjs        SITE / 站名 / 仓库地址（唯一信息源）
│   ├── data/taxonomy.json     分类树
│   ├── data/taxonomy.mjs      读取分类 + 中文标签拼音表
│   ├── lib/md.mjs             frontmatter 解析 + Markdown 渲染
│   ├── lib/html.mjs           layout() + ASSET_V 版本常量
│   ├── lib/versions.mjs       版本组收集（当前由 build.mjs 内联实现）
│   ├── styles/global.css      全站样式（浅深色 / 打印 / 响应式）
│   ├── assets/                app.js / search.js / cache.js / version.js
│   ├── content/docs/          官方文章
│   └── content/pages/         独立页面
├── scripts/                   gen-rss / new-post（可由 build.mjs 统一产出）
├── public/                    favicon.svg / sw.js / rss.xsl / robots.txt / .nojekyll
└── dist/                      构建产物，nginx 直接托管
```

### 四个硬约束

1. **所有站内链接是根绝对路径** `/docs/…`，必须部署在域名根，不能放子目录；
2. **换域名只改 `src/config/site.mjs` 的 `SITE` 一处**，重新构建即可；
3. **Service Worker 需 HTTPS**（`sw.js` 在根，`cache.js` 注册 `/sw.js`），HTTP 下缓存失效但不影响浏览；
4. **改 CSS/JS 后必须同时递增两个版本号**：
   - `src/lib/html.mjs` 的 `ASSET_V`
   - `public/sw.js` 的 `CACHE`
   
   少改一处，浏览器或 SW 会继续吃旧缓存，你会误以为「改了没生效」。

### nginx 配置（就是线上那段）

```nginx
server {
    listen 80 default_server;
    root /var/www/html;
    index index.php index.html;

    location ^~ /docs/ {
        root /var/www/html;
        try_files $uri $uri/index.html /docs/404.html;
    }
    location = /sw.js {
        root /var/www/html;
        add_header Cache-Control "no-cache";
    }
    location /assets/ { try_files $uri =404; }
    location ^~ /community-data/ { deny all; }
    location ~ ^/\.git { deny all; }

    location / { try_files $uri $uri/ /index.php?$query_string; }
    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php-fpm.sock;
    }
}
```

> 坑：`/community-data/` 必须**精确前缀**挡，不能写成 `location ~ ^/(community-data|articles)` 那种正则——它会把 `/articles` 这个正常页面路由一起 `deny` 成 403。

---

## 7. 怎么写官方文章（重点）

### 7.1 路径即 URL

```
src/content/docs/dev/node/foo.md   →   /docs/dev/node/foo/
src/content/docs/ops/github-actions/x.md → /docs/ops/github-actions/x/
```

构建时生成 `dist/docs/dev/node/foo/index.html`，所以 URL 末尾带 `/` 是自然的，不需要任何重写规则。

**铁律**：文件名只用 `a-z` / `0-9` / `-`，**禁止中文路径**。中文只出现在 frontmatter 的标题、标签里。

### 7.2 frontmatter 字段全表

```yaml
---
title: 文章标题                    # 必填
description: 一句话简介            # 省略则自动取正文第一段
pubDate: 2026-11-07                # 必填，YYYY-MM-DD
updated: 2026-11-08                # 可选，RSS 优先用这个
tags: [Node.js, ESM]               # 数组，可中文
category: dev                      # 必填，必须匹配 taxonomy.json 的 id
subcategory: node                  # 必填，必须匹配该大类下的 id
author: rainbowcrr-sys             # 留空或这个值 = 官方徽章；其他值 = 投稿徽章
draft: false                       # true 则整篇跳过，不生成任何页面
series: node-require-esm           # 版本组用
version: Node 22                   # 版本组用，显示在时间线按钮上
env: Node.js 22.12+                # 版本组用，环境说明
---
```

**最容易写错的三个点**：

- 字段名是 `pubDate`，**不是** `date`；
- 是 `subcategory`，**不是** `sub`；
- `category` / `subcategory` 必须**先在 `taxonomy.json` 里声明**，否则归类会掉到默认类。

### 7.3 可以直接复制的模板

把下面存成 `src/content/docs/dev/nginx/my-first-post.md`：

```markdown
---
title: 给 Nginx 加一个只读静态目录
description: 三行配置把 /docs/ 交给 nginx 直出，不经过 PHP。
pubDate: 2026-12-03
updated: 2026-12-03
tags: [Nginx, 静态站点]
category: dev
subcategory: nginx
author: rainbowcrr-sys
draft: false
---

## 为什么

静态页让 PHP 过一遍是纯浪费。用前缀 location 直接截断最省事。

## 配置

```nginx
location ^~ /docs/ {
    root /var/www/html;
    try_files $uri $uri/index.html /docs/404.html;
}
```

:::warn 改完先 nginx -t
reload 不检查语法，写错一个分号整站 502。
:::

## 验证

```bash
curl -I https://你的域名/docs/
```

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 404 | dist 没解回 | 重新 `node build.mjs` |
| 502 | php 块截走了 | 确认 `^~ /docs/` 在 `location /` 前面 |
```

> 注意：上面模板里为了展示，用了三层反引号嵌套。你实际写文件时，正文里的代码块用**普通三反引号**即可，不需要额外转义。

### 7.4 正文支持什么

- GFM 表格、围栏代码块（带语言标注）、行内代码、引用、图片、有序/无序列表、**任务列表** `- [x]`
- 容器：`:::note` / `:::tip` / `:::warn` / `:::details 展开标题` / `:::card` / `:::figure` / `:::video`
- 行内指令：`::btn|文字|链接`、`::badge|文字`、`::github{owner/repo}`
- 原生 HTML **白名单**：`<details>`、`<summary>`、`<br>`、`<kbd>` 放行，其它 HTML 一律转义（防注入）
- 标题自动生成锚点与右侧「本页目录」

### 7.5 分类与标签

`src/data/taxonomy.json` 是唯一分类树：

```json
{
  "categories": [
    {
      "id": "dev",
      "name": "开发",
      "description": "构建、运行时与服务端配置",
      "subcategories": [
        { "id": "nginx", "name": "Nginx" },
        { "id": "node", "name": "Node.js" }
      ]
    }
  ]
}
```

**加新分类**：往 `categories` 里加一项，写 `id`（只能用 ASCII）、`name`、`subcategories`。不用改任何其它文件，构建器会自动生成归档页、侧栏、分类 RSS。

**中文标签进 RSS 路径**走内置拼音表（如「持久化」→ `chi-jiuhua`），生僻字用 unicode 码位兜底（`u6301` 这种），保证路径**全 ASCII**，不会出现中文 URL 被编码成一串 `%E4%…`。

### 7.6 版本组（新旧教程共存）

目录：

```
src/content/docs/dev/node/node-require-esm/
├── meta.json
├── node20.md
└── node22.md
```

`meta.json`：

```json
{
  "group": "在 CommonJS 里加载 ESM 模块",
  "files": ["node20.md", "node22.md"]
}
```

规则：

- 按 `pubDate` **最大**判定最新版；
- 对外**只有一个 URL** `/docs/dev/node/node-require-esm/`；
- 点时间线按钮只换正文，**地址栏不变**；
- 旧版不进首页和全站 RSS，只在时间轴上存活；
- 新增版本：加一个 md + 把文件名写进 `meta.json` 的 `files`。

### 7.7 独立页面

```
src/content/pages/隐私/index.md   →   /privacy/
src/content/pages/使用教程/index.md →   /guide/
```

映射表在 `build.mjs` 的 `pageUrlMap`。独立页面不走分类树，不进 RSS，适合放隐私说明、教程、关于页。

### 7.8 写完文章后要做的事

```bash
# 1) 本地构建（零依赖，不需要 npm install）
cd /var/www/openref
node build.mjs
# 输出：build: 5 docs / 1 groups / 27 urls / 18 feeds / ASSET_V=v7

# 2) 把产物落到 nginx root
sudo cp -r dist/docs /var/www/html/docs
sudo cp -r dist/privacy /var/www/html/privacy
sudo cp dist/sw.js /var/www/html/sw.js
sudo chown -R www-data:www-data /var/www/html

# 3) 验证
curl -I https://rainbowcrrsys.de5.net/docs/dev/nginx/my-first-post/
curl -s https://rainbowcrrsys.de5.net/docs/sitemap.xml | grep my-first-post
```

**别忘了把 md 源文件推回仓库**，否则下次接力时新 VM 解出来的 `dist/` 里没有这篇文章。源码和产物都要在。

> 想省事：直接在仓库里改 `src/content/docs/…`，然后让 VM 上跑一次 `node build.mjs`。构建器是纯函数式的，重复跑结果一致，不会残留旧文件（每次先清空 `dist/`）。

### 7.9 常见问题对照

| 症状 | 原因 | 处理 |
| --- | --- | --- |
| 新文章没出现 | 忘了跑 `node build.mjs` | 重跑并 `cp -r dist/docs` |
| 404 但文件在 | URL 少了末尾 `/` | 用 `/docs/…/` 形式 |
| 分类归档里没有 | `category` 没在 taxonomy 声明 | 补 `taxonomy.json` |
| 改了 CSS 没变化 | 浏览器吃旧缓存 | 递增 `ASSET_V` + `sw.js` 的 `CACHE` |
| 中文标题乱码 | 文件名用了中文 | 文件名改 ASCII，中文放 `title` |
| 首页统计不变 | 只看 `mainDocs` | 确认 `draft: false` |

---

## 8. 怎么写社区文章 / 发讨论

和官方文档完全两条路，**不用碰 md 文件**：

1. 登录（`/login`），没账号先 `/register`（用户名只允许 `a-z 0-9 - _`）；
2. 点顶栏或页脚「写文章」→ `/a/new`；
3. 用自带 Markdown 编辑器写，填标题、标签，提交；
4. 文章出现在 `/articles`，**不会**出现在 `/docs/`；
5. 讨论在 `/discuss` → 「发讨论」，可选板块。

社区文章支持完整的评论、点赞、Star、收藏、回复；官方文章只读，这是两套系统刻意分开的。

账号能力还包括：个人页 `/u/你的名字`（简介、注册时间、关注/好友数、贡献格）、改名（**注册后只能改一次，旧名保留 45 天**）、我的文章 / 我的讨论 / 我的 Star / 最近获赞、通知、搜索、深浅色、中英文切换。

---

### 8.1 编辑器：手机 / 电脑都好用，写一半跑了也不丢

写社区文章、发讨论、编辑旧稿，用的是同一个 Markdown 编辑器：

| 地址 | 用途 |
| --- | --- |
| `/a/new` | 写新文章 |
| `/a/<id>/edit` | 编辑自己的文章 |
| `/t/new` | 发新讨论 |
| `/t/<id>/edit` | 编辑自己的讨论 |

#### 长什么样

- **电脑**：顶栏（返回 / 存草稿 / 重新写 / 预览 / 发布）→ 分组工具栏 → 左侧大纲 + 中间 A4 纸张 → 底部状态栏（字数、行数、字符数、草稿状态）。大纲点标题可跳转，工具栏能插入标题、粗体、代码块、引用、列表、任务、表格、链接、图片、@提及。
- **手机**：自动变单栏，大纲收起，工具栏横向滑动且每个按钮 ≥40px，顶部多出「编辑 / 预览」切换，输入框字号 16px（防 iOS 自动缩放），退出确认框从屏幕底部弹起、按钮 46px 高。
- 深浅色跟随全站，点顶栏 ◐ 切换。

#### 自动保存：六道兜底，断电前也尽量落盘

每敲一个字，**200 毫秒后**就把整份内容写进浏览器的 `localStorage`。除此之外还有六道保险：

1. 切到后台 / 锁屏 → `visibilitychange` 立刻写
2. 页面被隐藏 → `pagehide` 立刻写
3. 窗口失焦 → `blur` 立刻写
4. 关闭标签页 / 刷新 → `beforeunload` 立刻写，并弹浏览器原生提示
5. 每 **5 秒**定时兜底写一次
6. `Ctrl/⌘ + S` 手动「存草稿」

存进去的不只是正文，还有**标题、标签、板块下拉、勾选框**和时间戳。草稿键按「表单地址 + 文档 id」隔离，`/a/new` 和 `/a/xxx/edit` 互不串稿，编辑不同文章也不会互相覆盖。

#### 意外退出：下次打开自动恢复

浏览器崩了、系统蓝屏、停电、强杀进程、断网、误点关闭——只要浏览器配置文件还在，重开**同一个浏览器、同一个域名、同一个编辑器地址**，上次写的标题、正文、标签会全部自动填回去，顶部出现一条蓝色提示：

> 已恢复上次没发布的内容 · 保存于 14:32 · 不想用了就点「重新写一个」

- **不想要了**：点恢复条上的「重新写一个」，或顶栏「重新写」→ 草稿清空并刷新，回到干净页面；编辑旧稿时是回到服务端原文，不会把文章清空。
- **知道了**：点一下把提示条收起，内容照常留着。

> 如果上一次是点了「发布」但没成功（token 过期、断网、校验没过），提示会变成「上次提交没完成，内容已帮你找回」——内容一样找得回来。

#### 正常退出：会先问你

主动离开时不会闷头就走：

| 动作 | 发生什么 |
| --- | --- |
| 点站内链接 / 点「返回」/ 按安卓返回键 | 弹自定义确认框，三个选项 |
| 直接关标签页 / 关浏览器 | 浏览器原生「离开网站？」提示，同时立刻落盘 |

自定义确认框的三个选项：

- **保留草稿并离开**（默认推荐）→ 草稿留着，下次自动恢复
- **不保留，直接离开** → 清掉草稿，下次是干净页面
- **继续编辑** → 关掉弹框，回到编辑器

只有明确选了「不保留」才会真删。这一点和「自动落盘」不冲突：自动落盘是防意外，问你是给你反悔的机会。

#### 点「发布」之后

- 提交时**不删草稿**，只把它标记成「提交中」；
- 服务端保存成功 → 跳转文章页时下发一个一次性标记 → 前端把这份草稿清掉；
- 如果保存失败（断网、token 过期、标题为空被拦），没有这个标记，草稿原样留着，下次打开自动找回。

这样就不会出现「提交失败、内容却没了」这种最气人的情况。

#### 边界：必须说实话

草稿**只在本机这个浏览器里**，不上传服务器、不进加密保险箱。所以：

- 换手机、换电脑、换浏览器 → 草稿不跟过去
- 无痕 / 隐私模式、清浏览器数据、卸载浏览器 → 草稿会没
- 只有点「发布」**成功**之后，内容才写进服务器、才会在换 VM 接力后完整保留

一句话：**草稿是防「写一半出事」，发布才是真保存**。写长文随手按一下 `Ctrl/⌘ + S`，重要内容别只靠草稿。

这也回答了上一节那个问题：编辑器里没保存的内容属于「只在浏览器内存/本地存储里」的那一类，机器换不换跟它无关；发布成功后的内容属于加密保险箱那一类，换几次 VM 都在。

---

## 9. 改站名 / 改域名 / 改样式

| 想改什么 | 改哪里 | 还要做什么 |
| --- | --- | --- |
| 站名「Linux社区」 | `openref/src/config/site.mjs` 的 `SITE_NAME`，以及 PHP 的 `lib.php` 里 `home` 词条 | 重新 `node build.mjs`；PHP 立即生效 |
| 域名 | `site.mjs` 的 `SITE`（唯一信息源） | 重新构建；`sitemap.xml` / `robots.txt` / canonical / RSS 链接全跟着变 |
| 官方文档样式 | `openref/src/styles/global.css` | **递增 `ASSET_V` 与 `sw.js` 的 `CACHE`** |
| 主站样式 | `assets/app.css` | 强刷一次浏览器 |
| 深浅色 | 顶栏 ◐ | 存在本机 `localStorage`，无需服务端 |

字体统一用 `-apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", "PingFang SC"`，字重收敛在 550/650，字距归零，无渐变、无紫色装饰块。

---

## 10. 数据会不会丢？逐项说清楚

### 结论先给

**会完整保留的（换机器、关机、接力、换隧道之后都还在）：**

- 所有源码、配置、workflow、Worker 代码、nginx 配置 → GitHub 仓库明文
- 官方文档站全部 `.md` 源文件 + `dist/` 产物 + RSS/OPML/sitemap/llms → 仓库
- 账号、口令单向哈希、注册时间、简介、别名 → 加密保险箱
- 登录会话 → 加密保险箱（所以**换机器不用重新登录**）
- 社区文章、讨论、回复、板块、Star、赞、收藏、关注、好友、通知 → 加密保险箱
- 官方文档的「收藏」记录 → `favorites.d`，同样进保险箱
- 服务器文件树快照 → `state/autosave/snap_*`，分片进仓库
- 这份教程本身 → 仓库 + 站点 `/guide/`

### 不会保留的（只在内存里跑的东西）

- 当前 PTY 终端里的 shell 变量、历史命令、临时 `cd`
- 正在运行的进程内存：cloudflared 隧道进程本身、php-fpm worker、nginx worker 的运行时状态
- 机器上 `/tmp` 里**没被打包**的临时文件（下载到一半的压缩包、探针日志）
- 浏览器里**没提交**的表单草稿、编辑器里还没保存的内容
- 边缘 Worker 的 8 秒状态缓存、浏览器 / CDN 缓存
- 一次性 runner 的整个系统盘（本来就不要它）

这些丢了**不影响站**：它们本来就是可重建的运行时，下一次接力会重新生成。

### 唯一需要注意的窗口

`autosave` 每 **3~10 分钟**打包一次。如果你在「刚写完一篇文章」和「下一次打包」之间，机器恰好被回收，那么**这最后一次写操作**可能没进快照。

但要注意两层保护：

1. PHP 的写操作是**即时落盘**到 `/var/www/community-data/` 的，不是攒在内存里；
2. 加密保险箱和文件树快照是两套并行机制，且 `persist.py` 在关键操作后会立刻回写仓库。

所以实际风险窗口很小，且只影响「最近几分钟内的最后一条改动」，不会把历史数据一起带走。

### 口令特别说明

存的是**单向哈希**，不是明文。数据不丢，但**没法「找回原密码」**——这是设计如此，任何正规系统都这样。忘了只能重置。

### 怎么自己确认数据回来了

换机器后看这三处：

```bash
# 1) 账号在不在
sudo -u www-data php -r 'require "/var/www/html/community/lib.php";
  echo count(d_read($USERS_F)), " users / ", count(d_read($SESSIONS_F)), " sessions\n";'

# 2) 属主对不对（最常见的坑）
ls -ld /var/www/community-data
# 必须是 www-data:www-data

# 3) 静态站在不在
ls /var/www/html/docs/index.html
```

再在浏览器里刷新 `/`，登录态还在、文章还在，就是全回来了。

---

## 11. 日常操作速查

```bash
# 构建官方文档站
cd /var/www/openref && node build.mjs

# 落产物
sudo cp -r dist/docs /var/www/html/docs && sudo chown -R www-data:www-data /var/www/html

# 本机验证（不依赖公网）
for p in / /docs/ /articles /discuss /u/admin /api/whoami; do
  curl -s -o /dev/null -w "$p %{http_code}\n" -H 'Host: rainbowcrrsys.de5.net' http://127.0.0.1$p
done

# 检查 nginx 语法
sudo nginx -t && sudo nginx -s reload

# 看当前服务指向
cat state/services.json        # 仓库里那份，含 site / status / version

# 手动触发一次接力
# GitHub → Actions → 影子机预热 → Run workflow

# 看构建产出了多少东西
find dist -type f | wc -l
```

---

## 13. OpenClaw 私人助手（本地大模型）

这一节讲 `openclaw.rainbowcrrsys.de5.net`：一个只有你能打开的网页版 AI 助手，模型跑在 VM 本机，聊天内容不出这台机器。

### 13.1 怎么用

1. 打开 `https://openclaw.rainbowcrrsys.de5.net`
2. 浏览器弹账号口令框：用户名 `rainbowcrrsys`，口令是你设定的那组。**明文口令不写进任何文档、不进仓库、不出现在链接里**，只存在平台 Secret、Cloudflare Worker 和 VM 的加密保险箱里。
3. 进入后，OpenClaw 控制台还会要一次网关口令（同一组）。浏览器会记住，以后打开就是直接进聊天页。

之后发消息就行，回答由本机模型生成。

### 13.2 一次点击走了哪些路

```
浏览器
  ↓ https://openclaw.rainbowcrrsys.de5.net
Cloudflare 边缘 Worker（openclaw-edge）
  ├─ 校验账号口令：不对直接 401
  └─ 读 state/openclaw_services.json（三源并发，取 version 最大）
  ↓ 回源到状态里的专用隧道
cloudflared 隧道（每次换 VM 会换地址，域名不变）
  ↓ 127.0.0.1:18789
OpenClaw Gateway
  ├─ bind: loopback，只听本机
  ├─ auth.mode: password（不生成任何 token）
  ├─ controlUi.allowedOrigins: 固定域名
  └─ trustedProxies: 本机回环 + 由边缘重建的客户端归属头
  ↓ 127.0.0.1:11434
Ollama → qwen3:8b（约 5.2 GB，上下文 32768 tokens）
```

Worker 转发时会**先剥掉**客户端带的所有转发头，只用 Cloudflare 边缘注入、客户端伪造不了的那个客户端地址重建 `X-Forwarded-For`，网关才认这个代理。这也是前几次部署踩过的坑：不这么做，网关会回 `Proxy client attribution is required`。

### 13.3 别人为什么用不了

两道都是账号口令：

- 边缘层：用户名 + 口令，校验用的是口令的加盐摘要，摘要只存在于 Cloudflare 上运行的 Worker 脚本里，仓库里只有占位符模板。
- 网关层：OpenClaw 官方的 `password` 模式，控制台登录框自己再验一次。

**全程没有生成 token**，链接里也不带任何凭据。就算有人猜到那条随机隧道地址直接连，网关仍要口令。

### 13.4 数据存在哪，换 VM 怎么回来

| 东西 | 位置 | 怎么持久化 |
| --- | --- | --- |
| 配置、会话 sqlite、长期记忆、workspace（AGENTS/SOUL/MEMORY.md） | `/var/lib/openclaw/state` | 加密保险箱：AES-256-CBC + PBKDF2(20 万轮) + HMAC 验签，仓库里只有密文，钥匙在平台 Secret |
| 模型权重（5.2 GB） | `/home/runner/ollama-models` | GitHub Actions 缓存；没命中就自动 `ollama pull` |
| 源码、守护脚本、Worker 模板、workflow | 仓库 | 明文 + 版本回溯 |

**每次开新 VM 全自动发生的事**（`state/restore.sh` → `scripts/openclaw_boot.sh` 常驻守护）：

1. 保险箱解密，`/var/lib/openclaw/state` 按原路径解回，交还属主；
2. 装好 Ollama 与 OpenClaw CLI（Node 24 已满足官方要求）；
3. 起 `ollama serve`，确认 `qwen3:8b` 在（缓存命中就秒好，否则后台拉）；
4. 首次写 `openclaw.json`（本地模式、口令、32K 上下文、可信代理、允许的来源），之后你在控制台里改的都保留；
5. 起 Gateway，起**专用** cloudflared 隧道指向 18789；
6. 只有「当前主 VM」才写 `state/openclaw_services.json`，边缘 Worker 看到新 version 自动把域名切到新隧道。

判定「当前主 VM」的办法很朴素：拿本机主站隧道地址跟 `services.json` 里的 `site` 比，一样就说明主站流量在这台机上，OpenClaw 跟着同一台机走。预热机只做本地准备、不抢写状态，所以不会出现两台机互相覆盖、域名来回跳。

### 13.5 换 VM 后还能看什么

对话历史、长期记忆、工作区文件、模型配置、账号口令全部在保险箱里。登录控制台，历史会话照常列出来，`MEMORY.md` 里写过的事实也还在。

不跟着走的只有进程内存（网关、Ollama 的运行时状态）和没提交的表单草稿——这些本来就是可重建的。模型权重由缓存或自动重拉补上，不影响「还能用」。

### 13.6 出问题先看这几个文件

| 文件 | 看什么 |
| --- | --- |
| `state/openclaw_services.json` | `status` / `url` / `vm_id` / `model_ready` / `version` |
| `state/openclaw_boot.log` | 守护每步日志（装包、拉模型、起网关、写状态） |
| `state/openclaw_gateway.log` | 网关启动日志，配置写错时这里最清楚 |
| `state/openclaw_pull.log` | 模型下载进度 |
| `state/vault/meta.json` | 加密包里含哪些目录、打包时间 |

| 症状 | 原因 | 处理 |
| --- | --- | --- |
| 「正在切换机器，请 10 秒后刷新」 | 新 VM 预热中 | 等自动刷新，旧机还活着 |
| 401 | 账号口令没输 / 输错 | 重新输入 |
| 控制台登不进 | 网关口令没输 | 输同一组口令 |
| 消息不回 | 模型还没加载完 | 看 `openclaw_pull.log`、磁盘余量 |
| 网关起不来 | 配置缺 `gateway.mode` 或 `trustedProxies` | 看 `openclaw_gateway.log`，守护会重写 |

---

## 12. 已下线的内容

`bil.rainbowcrrsys.de5.net` 这个私有转发入口已经**完全删除**：

- 仓库里相关源码、网关、配置、部署脚本、探针、日志、快照条目全部清掉；
- 主站页面、页脚、顶栏里没有任何指向它的链接；
- nginx 里的 `/__bil__/` 转发块删除；
- Cloudflare 侧的 Worker 脚本、子域绑定、zone 路由、DNS 记录全部删除并复查为空；
- 每次新 VM 启动时 `restore.sh` 还会幂等再清一遍，保证旧快照不会把它带回来。

现在整个体系只剩三样：**Nginx + PHP + Node.js**，加一个纯静态 `dist/`。没有其它入口。

---

*这份教程同时发布在站上：`https://rainbowcrrsys.de5.net/guide/`*

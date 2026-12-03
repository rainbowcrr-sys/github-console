---
title: Nginx 反向代理与 PHP-FPM 最小可用配置
description: 一份能直接复制运行的 server 块，含前端控制器、真实 IP 透传与静态资源分流。
pubDate: 2026-11-07
updated: 2026-12-01
tags: [Nginx, PHP, 反向代理]
category: dev
subcategory: nginx
author: rainbowcrr-sys
draft: false
---

## 为什么需要前端控制器

当一个域名上同时存在**纯静态文档**和**动态 PHP 应用**时，最省心的做法是让 nginx 先找真实文件，找不到再统一交给 `index.php`。这样 URL 里不出现 `.php`，静态资源也不会被 PHP 解释器白白过一遍。

## 完整 server 块

```nginx
server {
    listen 80;
    server_name example.com;
    root /var/www/html;
    index index.html index.php;

    # 静态文档：命中即返回，不进 PHP
    location ^~ /docs/ {
        try_files $uri $uri/index.html /docs/404.html;
    }
    location ~* \.(css|js|png|svg|ico|woff2|avif|webp)$ {
        expires 7d;
        add_header Cache-Control "public, immutable";
    }

    # 真实 IP：前置 CDN 时必须先 trust，否则限次会全站共享一个 IP
    set_real_ip_from 0.0.0.0/0;
    real_ip_header CF-Connecting-IP;

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/run/php/php-fpm.sock;
        fastcgi_param HTTP_COOKIE $http_cookie;
        fastcgi_param REQUEST_SCHEME https;
    }
}
```

:::warn 改完必须 nginx -t
`reload` 不会帮你检查语法错误。先 `nginx -t`，返回 `syntax is ok` 再 `nginx -s reload`。写错一个分号，整站会直接 502。
:::

## 三个容易踩的坑

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| PHP 文件被当成源码下载 | `\.php$` 块缺失 | 补 `fastcgi_pass` 指向正确 socket |
| 所有用户被限成同一个 IP | 没 trust CDN 头 | `real_ip_header` 设为边缘透传的头 |
| Cookie 在 PHP 里读不到 | fastcgi 参数没带 | 显式加 `fastcgi_param HTTP_COOKIE` |

:::note socket 路径不是固定的
Debian/Ubuntu 常见 `/run/php/php-fpm.sock`，但版本号会变。用 `ls /run/php/` 确认，别照抄。
:::

## 验证

```bash
curl -I https://example.com/docs/
curl -H 'CF-Connecting-IP: 203.0.113.7' https://example.com/api/whoami
```

第一条必须是 `200` 且返回 HTML；第二条应回显 `203.0.113.7`。::btn|回到文档首页|/docs/

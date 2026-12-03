---
title: 临时 Runner 上的数据持久化与接力
description: 机器每 1~3 小时销毁一次，如何让用户数据、登录态和服务配置完整回到新机器。
pubDate: 2026-11-20
updated: 2026-12-02
tags: [GitHub Actions, 持久化, 加密]
category: ops
subcategory: github-actions
author: rainbowcrr-sys
draft: false
---

## 问题

GitHub 托管的 Actions runner 是**一次性**的：job 结束即销毁，磁盘、内存、进程全部消失。如果站点跑在这台机器上，账号、文章、登录会话都会随它一起没。

## 分层保存

| 数据 | 去向 | 是否加密 |
| --- | --- | --- |
| 源码、workflow、前端 | 公共仓库明文 | 否 |
| 用户表、会话、Cookie 罐 | 仓库内密文包 | 是 |
| 密钥 | 平台 Secret | 不入仓库 |

关键规则：**敏感目录根本不进明文快照**。不是「加密后提交」，也不是「提交完再删」，而是扫描阶段就跳过。

## 打包与还原

```bash
# 每台机器每 3~10 分钟
tar czf plain.tgz -C / var/www/community-data
openssl enc -aes-256-cbc -md sha256 -pbkdf2 -iter 200000 \
  -in plain.tgz -out data.bin -pass file:/run/community/key
```

新机器预热阶段反向执行：先验 HMAC，再解密，最后 `tar xzf - -C /` 按原路径解回。

:::warn 解包属主
root 解包会把目录变成 `root:root 700`，而 php-fpm 跑在 `www-data`，结果是用户表整个读不到、所有人变匿名。解包后必须 `chown -R www-data:www-data /var/www/community-data`。
:::

## 顺序不能反

1. 下载密文包 → 验签 → 解密 → 按原路径还原
2. 交还属主
3. 重启 nginx / php-fpm / 隧道
4. 健康检查全绿后，才把流量切到新机
5. 旧机保温数分钟后由平台回收

:::details 为什么密钥不放仓库文件里
公共仓库里同时出现密文和解码代码时，只要密钥也在仓库，等于把锁和钥匙放在一起。平台 Secret 写入后连仓库持有者都读不回明文，只有 workflow 启动那一瞬注入到 tmpfs，机器销毁即消失。
:::

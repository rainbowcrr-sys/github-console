# community auth · 注册 / 登录 + 防护

**这一版没有密钥、没有 GitHub Secrets、没有 `/etc/community`、没有加密。**
`.d` 改成**自定义二进制容器**，只有 `require lib.php` 的程序能读写。

只做了注册、登录、退出、首页占位。发帖 / 详情 / 回复没做。

## `.d` 到底是什么

```
文件 = "CMTY" | ver(1) | flags(1) | count(u32 BE)
     | ENCODE( TLV... ) | crc32(u32 BE)
TLV  = klen(u16 BE) | key | vlen(u32 BE) | val(json)
ENCODE = 逐字节 b -> (b + 0x37 + i) & 0xFF   ← 纯格式编码，无密钥
```

- **不是加密**：没有 AES、没有 HMAC、没有 secret.key。算法就写在 `lib.php` 里，谁加载了这个程序谁就能解 —— 正是你要的「只有加载了我的东西的才能看懂」。
- `cat` / `grep` / `file` / `json_decode` / `sqlite3` 全部打不开，`grep alice` 命中不到；必须先 `require lib.php` 调 `d_read()`。
- 改一个字节 CRC 就拒，损坏文件返回空数组而不是半截数据。
- `users.d`（用户）、`reg.d`（IP 命中 + 表单 token 表 + 已用表）、`sessions.d`（登录态）三份都是这个格式，全在 `/var/www/community-data/`，在自动保存白名单里，换 VM 原样回来。

## 密钥逻辑整个删掉后，靠什么

| 原来靠密钥 | 现在 |
|---|---|
| AES 加密 `.d` | 自定义二进制编码层（无密钥） |
| HMAC 签名表单 token | **服务端 token 表**：随机值签发进 `reg.d`，提交查表、核销；表里没有的一律拒，攻击者造不出来 |
| HMAC 签名登录 Cookie | **服务端 session 表**：Cookie 只是 48 位随机 `sid`，`sessions.d` 里查 `sid => 用户名`；不可预测，换 VM 表随快照回来 |

所以：不用填 Secrets、不用 `read -rs`、workflow 不用注入、autosave 不用排除任何密钥目录。之前那套补丁全部作废，已从包里删掉。

## 你的要求 → 落在哪

| 要求 | 实现 |
|---|---|
| 特殊二进制，只有加载了我的东西能看懂 | 上面的 `CMTY` 容器 + `d_read/d_write` |
| 用户名只许 `a-z 0-9 - _` | `preg_match('/^[a-z0-9_-]+$/', $name)`，前后端各一道 |
| 注入的 PHP 当文本显示，不执行 | 用户输入只进 `.d`，永不拼进 `.php`、不 `include`/`eval`；输出全走 `h()` = `htmlspecialchars(ENT_QUOTES)` |
| 每 IP 每小时最多 2 次成功注册，**失败不算** | 只有写用户成功才 `ip_reg_hit()` |
| 登录不限 | `login.php` 只验用户名+口令，无限次、无 IP 限、无 token、无蜜罐 |
| 中英文，一次切换全站有效 | `?lang=zh/en` 写一年 Cookie，每页 `require lib.php` 自动读 |
| 换 VM 老登录态还在 | `sessions.d` 在 `/var/www` 白名单里，随快照解回 |

**口令**仍是 `password_hash()` bcrypt 单向哈希（这不是「加密 .d」，是口令存储，保留）。

## 挡机器注册（全免费、全本地）

- 蜜罐 `name="website"`（CSS 挪出屏幕，脚本无脑填就拒）
- 服务端 token 表：<2 秒提交 = `err_fast`；核销过 = `err_bot`；伪造 = `err_bot`
- 每 IP 每小时 2 次成功
- 一键关：`echo 0 | sudo -n tee /var/www/community-data/reg_open`
- 没加图片验证码、没加 Turnstile、没加账号总数上限

## 部署

`install.sh`（或 `deploy-oneline.txt` 那一行）落 5 个 PHP、建目录、补 nginx real_ip、`php -l` 自检。
`site-edge.js` 反代构造 headers 后补两行（见 `site-edge-ip.patch.js`）：

```js
const cip = request.headers.get('CF-Connecting-IP');
if (cip) headers.set('CF-Connecting-IP', cip);
headers.set('X-Forwarded-Proto', 'https');
```

> 不补这行，cloudflared 回源全是 `127.0.0.1`，所有访客被当成一个 IP，全站每小时只能注册 2 个人。

访问：
```
https://rainbowcrrsys.de5.net/community/register.php
https://rainbowcrrsys.de5.net/community/login.php
```

## 必须知道的边界

1. **二进制 ≠ 加密**：拿到 `lib.php` 的人就能解出 `users.d`。它挡的是「顺手 cat/grep 一眼看到」，不是「只有服务端能解」。解出来也只是 bcrypt 哈希，不是口令。
2. **登录不限 = 可以无限试口令**，这是你定的，没替你加。
3. 仓库仍是 public：别把 `.env`、真实凭据、个人隐私往 `/var/www` 放。
4. 每 1~3 小时 VM 轮换仍闪断 1~2 分钟；正在提交的那一下会断，重发即可。
5. 沙盒无 php 运行时：本包用**等价参考实现 + tree-sitter PHP8 语法解析**跑通 **39/39**，`install.sh` 会在真机上 `php -l`。
6. `h()` 已在 `lib.php`，下一块发帖页 `require` 就自动带上「正文当文本显示」。

## 下一块（等你点）

首页帖子列表 → 发帖页 → 帖子详情页（带回复框）。

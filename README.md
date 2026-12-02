# github-console · 纯终端 + 全自动持久化

零外部服务器。GitHub Actions 里跑一台 Ubuntu VM，页面连的是这台 VM 的**真实 PTY bash**，
和 VPS 终端一样：交互式脚本会停在半行提示等你回答，`Ctrl+C` 能停掉当前进程。

## 两个固定入口

```
访客 → https://rainbowcrrsys.de5.net              ── site-edge ──→ VM:80 nginx
你   → https://administratorterminal.rainbowcrrsys.de5.net/?k=<口令> ── panel-edge ──→ 终端页
```

- **主站**：Cloudflare Worker 反代到当前 VM 的 cloudflared 隧道。
- **终端**：Worker 校验口令后直接返回 `index.html`，**不依赖隧道**。
  所以接力换 VM 的那 1~2 分钟里，终端入口照样能打开；主站则显示
  `{"status":"switching","retry":10,"msg":"服务切换中，请刷新"}` + 10 秒自动刷新。
- **低延迟通道**：Worker 把 `/io/*` 同域反代到 VM 里 `pty_bridge.py` 起的
  `127.0.0.1:8088`。页面长轮询 `/io/out`、POST `/io/in`，**直接读写同一个 PTY fd**，
  不经过 GitHub commit，端到端约 0.1~0.3 秒，接近本地终端。
  仓库里的 `state/live/session.json` 降为 10 秒一次的兜底，快通道断了才回退。
  三条隧道：主站 `:80`、终端 I/O `:8088`，互不串。
- 两个域名永久固定，接力只换 `state/services.json` 里的内部隧道地址，用户无感。
- 口令由 GitHub Actions secret 注入 Worker，仓库里只有占位符 `__PANEL_KEY__`。
  首次带 `?k=` 访问后靠 HttpOnly Cookie 免带。
- **终端页首次打开要粘贴一次访问令牌**（只存浏览器 localStorage，不写入仓库）。
  换域名 / 换设备后 localStorage 是空的，需要重新粘一次。

## 真 SSH（手机也能用）

除了网页终端，VM 里的 **sshd(22)** 会通过免费 TCP 隧道暴露到公网，手机装
Termius / JuiceSSH 之类 SSH 客户端就能直连，**走的是标准 SSH 协议**，不是网页模拟。

- 连接信息写在 `state/services.json` 的 `ssh` 字段，终端页顶部会自动显示一行
  `ssh -p <端口> runner@<域名>`，地址变了自动刷新
- 用户名 `runner`，密码 = 你的访问口令（`?k=` 后面那串），不写进仓库
- `state/restore.sh` 每次新 VM 都会写 `00-github-console.conf` 打开密码登录
  （镜像自带的 `60-cloudimg-settings.conf` 默认是 `no`，必须靠字典序更前的文件覆盖）
- `scripts/ssh_tunnel.py` 守护：Pinggy 免费 TCP 隧道，出站 443、无需账号；
  **免费层约 60 分钟过期且地址会变**，守护每 50 分钟主动重连并发布新地址，
  发布前会先校验 DNS 真的能解析，避免给你一个连不上的地址

⚠️ 免费隧道地址每约 60 分钟变一次（换 VM 也变），手机 SSH App 里要改成页面上
显示的最新 `host:port`。想要固定地址得用 Cloudflare Named Tunnel + Zero Trust
浏览器 SSH，那个要额外配置。

## 环境

每次新 VM 由 `state/restore.sh` 自动初始化：

1. **卸载** Apache2 与 1Panel（apt 包、配置、unit、运行时目录），释放 80 端口
2. **装齐** `nginx` `php-fpm` `php-cli` `nodejs` `npm`
3. 从仓库解回最新快照（用户数据按原路径还原）
4. **重放**安装状态：apt 差集 / npm -g / pip / 项目依赖 / docker / unit / crontab / `~/autostart`
5. 拉起 nginx / php-fpm，确认 80 端口返回 nginx
6. 开主站隧道并写 `state/services.json`

**每次新 VM 都会检查并删掉 Apache2 Ubuntu 自带的橙色 "It works!" 默认页**
（连快照里带回来的也删），并删掉 nginx 自带的 `index.nginx-debian.html`。
首页 `index.html` 会写入一个**唯一标记**（`GITHUB-CONSOLE-CLEAN-<时间>` + VM run id），
所以主站永远不可能出现 Apache / nginx 的欢迎页，打开就能看出当前是哪台机器。
你自己的 `index.html` 按内容判断，**绝不动**（旧版 3.6 会无条件删，已修）。
放网站文件进去即可，改完自动进快照，换 VM 原样回来。

标准端口：`80` 归 nginx；`443 / 8080 / 3000 / 3306` 一律不碰、留给你建站用
（`8088` 是内部 PTY I/O，不占公网入口）。apache2 与 1Panel 每次接力被硬卸，不会再抢端口。

## 全自动持久化：什么都不用管

- PTY 启动时 `setsid` 后台起 `scripts/autosave.py --watch`，完全脱离终端
- 每轮随机 **3~10 分钟**扫一遍白名单目录，内容指纹没变就静默跳过，变了才提交
- 会话到点自动接力 → 全新 VM → 后台自动跑 `restore.sh` 解回快照 → 装环境 → 终端照常用

覆盖：`~/`、`/opt`、`/www` `/var/www` `/srv`、`/etc/nginx` `/etc/php` `/etc/caddy`
`/etc/systemd/system`、`/etc/letsencrypt`（证书）、`/var/lib/{mysql,redis,postgresql}` 等。
不扫 `/proc /sys /dev /run`、镜像自带的 `/usr`、`/opt/hostedtoolcache`、work checkout。

## 装过的东西也全部会回来

`autosave.py` 每轮除了扫文件，还会采集一份**结构化安装清单**写进 manifest 的
`install` 段，并且**这份清单本身也进指纹**——所以哪怕你只 `apt install` 了一个包、
没往用户目录写任何文件，也会立刻触发一次保存，不会漏记。

接力时 `state/restore.sh` 调 `scripts/replay_install.py` 自动重放：

| 装的东西 | 怎么回来 |
|---|---|
| `apt install` 的任何包 | 对比 `dpkg --get-selections` 差集，缺的自动 `apt-get install` |
| `npm i -g` 全局包 | `npm install -g`（含版本号，可复现） |
| `pip install --user` | `pip install --user -r` 重放 |
| 项目里的 `node_modules` | 自动扫所有 `package.json`，有 lock 走 `npm ci`，没有走 `npm install` |
| `/usr/local/bin` 下自己放的命令 | <2MB 的逐个进快照，解包白名单放行 |
| `docker pull` 的镜像 | 自动 `docker pull` |
| systemd 自启服务 | 只重放 `/etc/systemd/system` 下你自建的 unit，镜像自带的 90+ 个一律不动 |
| crontab | 自动恢复 |
| 想开机就跑的进程 | 启动脚本放 `~/autostart/*.sh`，每次接力自动后台拉起 |

两个诚实的边界：
- **这是「自动重放」不是「整块磁盘字节搬运」**——`/usr` 镜像层几 GB、一个中型
  `node_modules` 就几百 MB，塞进 GitHub 仓库会直接撑爆 1GB 软上限。重放的效果是
  命令能用、依赖齐全、服务已启动，只是新 VM 上要花几十秒到几分钟装回来。
- **进程内存态 / 正在飞的请求不保**：服务靠 unit 和 `~/autostart` 自动重新拉起，
  不是「接着上一秒继续跑」。这是 Actions 临时 VM 的物理限制。
- **硬清项只有 `apache2` 和 `1panel`**（你明确不要面板、要 80 归 nginx），
  这两个每次接力固定卸掉，别装它们；其余包一律自动回来。
- 最坏丢最后一次保存后 ≤10 分钟的改动，段末 `sync` + 强制快照兜底。

## 会话时长与接力

- 每轮随机 **60~180 分钟**；段内固定留 **15 分钟**给影子机预热
- 影子机（独立 workflow）和旧机并存：解快照 → 装环境 → 起隧道 → 健康检查
- **不绿就不写 ready**，Worker 一直停在切换页，绝不把半启动的机器露出去
- 段末 `sync` + 强制最后一次全量快照，旧机保温 8 分钟后退场
- `relay.yml` 是兜底接力，`standby_guard.py` 处理预热失败的恢复

## 页面功能

- 终端仿真：半行提示、`\r` 进度条、ANSI 处理、原文直通
- 全键盘浮层（可拖动）：F1–F12、数字行、Caps/Shift/Ctrl/Alt/Space、方向键、
  Ins/Del/Home/End/PgUp/PgDn、`^C ^D ^Z ^L`；CTRL 选中后点 C = Ctrl+C
- `⧉ 会话`：列 / 取消 / 删除 runs，新建会话可选是否继承数据
- `⇪ 持久化`：开关、快照状态、可点开的小文件、立即保存一次
- 配置写进 `state/console_config.json`，换设备 / 接力不丢

内置 `clear`、`:status`。`↻` 强制重载最新版。

## 输入通道

Contents API 同路径写必须串行、更新带 sha、创建不带 sha。每个输入写一个**全新唯一文件**
（只 create），所有发送排进 `sendChain` 一次只发一个，失败退避重试 6 次 → 不再 409/422。
序号统一 `Date.now()*1000` 量级；`pty_bridge.py` 每 3 分钟用 Git Tree API 清已消费的
`state/in/`，避免目录堆到 GitHub 1000 文件上限。

## 公开镜像

`github-console-status` 仓库只放 `services.json` 与 `index.html`，供两个 Worker 匿名读取。
`mirror.yml` 每 5 分钟定时同步（VM 用 `GITHUB_TOKEN` 写的 push 不触发工作流）。
Worker 三源并发取 `version` 最新的一份，镜像落后几分钟也不会误卡切换页。

## 部署 Cloudflare 侧

在 Actions 里跑一次 **Cloudflare 入口部署**（`workflow_dispatch`）：
用 secrets 里的 `CF_API_TOKEN` / `CF_ACCOUNT_ID` / `PANEL_KEY` 上传两个 Worker、
绑定两个自定义域名，并摘掉旧入口。密钥只从 secrets 注入，不打印、不进任何仓库文件。

## 诚实的边界

- **会闪断**：每 1~3 小时换一次 VM，切换窗口 1~2 分钟，刷新即可恢复。
- **进程 / 内存状态不保**：只保文件和软件清单。
- **单文件 >200MB 跳过**；快照 4MB 分片，仓库软上限 1GB。
- **仓库是 public**：快照里可能有 `/etc` 配置和你写的文件；长期用建议转私有。
- GitHub Actions 是 CI/CD 环境，不是生产托管；真要 24h 在线请用常开 VPS。

停接力：建 `state/relay.off`。暂停自动保存：建 `state/autosave.off`。
